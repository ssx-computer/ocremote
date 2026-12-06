// ocbridge — 运行在 PC 上的桥接服务器。
// 它把只监听 127.0.0.1 的 opencode serve 安全地暴露给局域网/VPN 中的手机：
//   - 自动拉起 opencode serve 并读取其随机密码
//   - 生成配对码 + 长期 Token（保存在 ~/.ocbridge.json，重启不变）
//   - mDNS 广播 _ocbridge._tcp，手机可自动发现
//   - /api/* 全部反向代理到 opencode，并注入 Basic Auth
//   - Windows 下默认以系统托盘 + 控制面板的 GUI 模式静默运行
package main

import (
	"context"
	"flag"
	"fmt"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"sync"
	"time"
)

const bridgeVersion = "1.1.0"

var (
	listenHost    = flag.String("hostname", "0.0.0.0", "桥接监听地址")
	listenPort    = flag.Int("port", 8790, "桥接监听端口")
	ocPort        = flag.Int("oc-port", 4096, "opencode serve 端口")
	workDir       = flag.String("dir", "", "opencode 工作目录（默认当前目录）")
	noLaunch      = flag.Bool("no-launch", false, "不自动启动 opencode serve（要求已在运行）")
	fixedToken    = flag.String("token", "", "固定 Token（默认自动生成并保存）")
	fixedOCBin    = flag.String("opencode", "opencode", "opencode 可执行文件路径")
	noMdns        = flag.Bool("no-mdns", false, "禁用 mDNS 广播")
	pairCodeTTL   = flag.Duration("pair-ttl", 15*time.Minute, "配对码有效期")
	guiMode       = flag.Bool("gui", defaultGUIMode(), "启用系统托盘 + 控制面板 GUI（Windows 默认开启）")
	silent        = flag.Bool("silent", false, "静默启动（隐含 -gui，无控制台窗口）")
	installAuto   = flag.Bool("install-autostart", false, "写入当前用户开机自启项后退出")
	uninstallAuto = flag.Bool("uninstall-autostart", false, "删除当前用户开机自启项后退出")
)

// guiApp 给 Windows GUI 提供运行时状态和操作入口。
type guiApp struct {
	pairer *pairer
	oc     *opencodeManager
	port   int
	dir    string
	onExit func()
}

func main() {
	flag.Parse()

	if *silent {
		*guiMode = true
	}

	// 自启管理：由控制面板菜单或命令行调用。
	if *installAuto {
		if err := setAutostart(true, *workDir); err != nil {
			fatal("写入开机自启失败: %v", err)
		}
		fmt.Printf("✔ 已开启开机自启（静默启动）\n")
		return
	}
	if *uninstallAuto {
		if err := setAutostart(false, *workDir); err != nil {
			fatal("关闭开机自启失败: %v", err)
		}
		fmt.Printf("✔ 已关闭开机自启\n")
		return
	}

	// GUI 模式下 stdout/stderr 重定向到日志文件，保持完全静默。
	if *guiMode {
		if err := prepareGUI(); err != nil {
			fmt.Fprintf(os.Stderr, "准备 GUI 日志失败: %v\n", err)
			return
		}
	}

	// 1. 配置（Token 持久化）
	cfgPath := configPath()
	cfg := loadConfig(cfgPath)
	if *fixedToken != "" {
		cfg.Token = *fixedToken
	}
	if cfg.Token == "" {
		cfg.Token = randomToken(32)
		saveConfig(cfgPath, cfg)
	}

	// 2. opencode 进程管理
	dir := *workDir
	if dir == "" {
		if d, err := os.Getwd(); err == nil {
			dir = d
		}
	}
	if st, err := os.Stat(dir); err != nil || !st.IsDir() {
		fatal("工作目录不存在或不是目录: %s", dir)
	}
	oc := newOpencodeManager(opencodeOptions{
		Bin:       *fixedOCBin,
		Port:      *ocPort,
		Dir:       dir,
		AutoStart: !*noLaunch,
	})
	if err := oc.ensureRunning(context.Background()); err != nil {
		fatal("无法连接或启动 opencode: %v\n如果你已手动运行 opencode serve，请检查端口；否则确认 opencode 在 PATH 中。", err)
	}
	info := oc.info()
	fmt.Printf("✔ opencode v%s 已就绪 (127.0.0.1:%d, 工作目录 %s)\n", info.Version, oc.port(), dir)

	// 3. 配对码
	pairer := newPairer(*pairCodeTTL)

	// 4. HTTP 服务
	srv := newBridgeServer(cfg, oc, pairer, bridgeOptions{
		Host: *listenHost,
		Port: *listenPort,
	})

	// 5. mDNS
	if !*noMdns {
		startMdns(info.Hostname, *listenPort, srvName(info.Hostname))
	}

	// 启动信息
	fmt.Println("──────────────────────────────────────────────")
	fmt.Printf("  ocbridge v%s  —  opencode 远程遥控桥\n", bridgeVersion)
	fmt.Println("──────────────────────────────────────────────")
	fmt.Printf("  手机与电脑需在同一网络（或 Tailscale 等组网）\n")
	fmt.Printf("  本机局域网地址:\n")
	for _, ip := range lanIPs() {
		fmt.Printf("    http://%s:%d\n", ip, *listenPort)
	}
	fmt.Println("  ────────────────────────────────────────")
	fmt.Printf("  配对码:  %s   (有效期 %s)\n", pairer.current(), *pairCodeTTL)
	fmt.Printf("  在 App「连接」页输入电脑 IP / 自动发现，然后输入配对码\n")
	fmt.Println("──────────────────────────────────────────────")

	go func() {
		if err := srv.start(); err != nil && err != http.ErrServerClosed {
			fmt.Printf("!! HTTP 服务异常: %v\n", err)
		}
	}()

	// 健康检查：opencode 挂了就自动重启
	go func() {
		for {
			time.Sleep(5 * time.Second)
			if err := oc.ensureRunning(context.Background()); err != nil {
				fmt.Printf("!! opencode 掉线: %v（正在尝试重启…）\n", err)
			}
		}
	}()

	var shutdownOnce sync.Once
	shutdown := func() {
		shutdownOnce.Do(func() {
			ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
			defer cancel()
			srv.shutdown(ctx)
			oc.stop()
			fmt.Println("ocbridge 已退出")
		})
	}

	// 6. GUI 模式：托盘 + 控制面板，消息循环阻塞在这里。
	if *guiMode {
		err := runGUI(&guiApp{
			pairer: pairer,
			oc:     oc,
			port:   *listenPort,
			dir:    dir,
			onExit: shutdown,
		})
		// 无论消息循环是正常退出、窗口销毁还是异常返回，都清理 opencode 进程树。
		shutdown()
		if err != nil {
			fatal("GUI 运行失败: %v", err)
		}
		return
	}

	// 7. 控制台模式（兼容旧行为）
	sig := make(chan os.Signal, 1)
	signal.Notify(sig, os.Interrupt)
	<-sig
	fmt.Println("\n正在退出…")
	shutdown()
}

func fatal(f string, args ...any) {
	message := fmt.Sprintf("ocbridge: "+f+"\n", args...)
	fmt.Print(message)
	showFatalGUI(message)
	os.Exit(1)
}

func configPath() string {
	home, err := os.UserHomeDir()
	if err != nil {
		return ".ocbridge.json"
	}
	return filepath.Join(home, ".ocbridge.json")
}

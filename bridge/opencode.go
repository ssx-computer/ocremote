package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"os/exec"
	"regexp"
	"strings"
	"sync"
	"syscall"
	"time"
)

// opencodeManager 负责 opencode serve 进程的生命周期：
// 探测 → 启动 → 抓取 stdout 上的 "server password <xxx>" → 提供基础信息。
type opencodeManager struct {
	opts       opencodeOptions
	mu         sync.Mutex
	password   string
	cmd        *exec.Cmd
	infoData   *ocInfo
	client     *http.Client
	activePort int
}

type opencodeOptions struct {
	Bin       string
	Port      int
	Dir       string
	AutoStart bool
}

type ocInfo struct {
	Version  string   `json:"version"`
	Pid      int      `json:"pid"`
	Hostname string   `json:"hostname"`
	URLs     []string `json:"urls"`
}

func newOpencodeManager(o opencodeOptions) *opencodeManager {
	return &opencodeManager{
		opts:       o,
		client:     &http.Client{Timeout: 4 * time.Second},
		activePort: o.Port,
	}
}

func (m *opencodeManager) port() int {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.activePort == 0 {
		return m.opts.Port
	}
	return m.activePort
}

func (m *opencodeManager) setPort(p int) {
	m.mu.Lock()
	m.activePort = p
	m.mu.Unlock()
}

func (m *opencodeManager) baseURL() string {
	return fmt.Sprintf("http://127.0.0.1:%d", m.port())
}

// probe 检查 opencode serve 是否可用。密码可能来自:
//  1. 上次启动抓取的（进程仍在）
//  2. 环境变量 OPENCODE_SERVER_PASSWORD
//  3. 无密码（老版本）
func (m *opencodeManager) probe() (*ocInfo, error) {
	pw := m.currentPassword()
	for _, candidate := range []string{pw, ""} {
		if candidate == "\x00" {
			continue
		}
		req, _ := http.NewRequest("GET", m.baseURL()+"/api/info", nil)
		if candidate != "" {
			req.SetBasicAuth("opencode", candidate)
		}
		resp, err := m.client.Do(req)
		if err != nil {
			return nil, err
		}
		defer resp.Body.Close()
		body, _ := io.ReadAll(io.LimitReader(resp.Body, 64<<10))
		if resp.StatusCode == 200 {
			var info ocInfo
			if err := json.Unmarshal(body, &info); err == nil && info.Version != "" {
				if candidate != "" {
					m.setPassword(candidate)
				}
				return &info, nil
			}
		}
		// 401 → 密码不对，试下一个 candidate
	}
	return nil, errors.New("认证失败")
}

func (m *opencodeManager) currentPassword() string {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.password != "" {
		return m.password
	}
	return os.Getenv("OPENCODE_SERVER_PASSWORD")
}

func (m *opencodeManager) setPassword(pw string) {
	m.mu.Lock()
	m.password = pw
	m.mu.Unlock()
}

var pwRe = regexp.MustCompile(`(?i)server\s+password\s+(\S+)`)

// ensureRunning 探测；不可用且允许自动启动时拉起子进程。
func (m *opencodeManager) ensureRunning(ctx context.Context) error {
	if info, err := m.probe(); err == nil {
		m.mu.Lock()
		m.infoData = info
		m.mu.Unlock()
		return nil
	}
	if !m.opts.AutoStart {
		return errors.New("opencode serve 未运行（--no-launch 模式）")
	}
	return m.launch()
}

// launch 启动 opencode serve 并从 stdout 抓取密码行。
func (m *opencodeManager) launch() error {
	m.stopInternal() // 清理旧进程

	// 4096 可能被一个旧 opencode 占着，而新 bridge 不知道它的随机密码。
	// 这种情况下自动使用下一个空闲端口，避免等待 30 秒后启动失败。
	port := m.opts.Port
	if !portFree(port) {
		alt, ok := nextFreePort(port+1, port+20)
		if !ok {
			return fmt.Errorf("opencode 端口 %d 已被占用，且找不到可用的备用端口", port)
		}
		fmt.Printf("!! 端口 %d 已被其它进程占用，opencode 改用 %d\n", port, alt)
		port = alt
	}
	m.setPort(port)

	cmd := exec.Command(m.opts.Bin, "serve", "--port", itoa(port), "--hostname", "127.0.0.1")
	cmd.Dir = m.opts.Dir
	cmd.Env = os.Environ()
	cmd.SysProcAttr = hideWindow()

	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return err
	}
	if err := cmd.Start(); err != nil {
		return fmt.Errorf("启动 opencode 失败: %w", err)
	}
	m.mu.Lock()
	m.cmd = cmd
	m.mu.Unlock()

	// 后台持续读 stdout，抓密码
	go func() {
		buf := make([]byte, 4096)
		var acc bytes.Buffer
		for {
			n, err := stdout.Read(buf)
			if n > 0 {
				acc.Write(buf[:n])
				if match := pwRe.FindStringSubmatch(acc.String()); match != nil {
					m.setPassword(match[1])
					acc.Reset()
				}
				// 防止无限增长
				if acc.Len() > 1<<20 {
					acc.Reset()
				}
			}
			if err != nil {
				return
			}
		}
	}()

	// 等服务起来（最多 30s）
	deadline := time.Now().Add(30 * time.Second)
	for time.Now().Before(deadline) {
		time.Sleep(300 * time.Millisecond)
		if info, err := m.probe(); err == nil {
			m.mu.Lock()
			m.infoData = info
			m.mu.Unlock()
			return nil
		}
		if cmd.ProcessState != nil { // 已退出
			return fmt.Errorf("opencode serve 进程退出")
		}
	}
	return errors.New("等待 opencode serve 就绪超时")
}

func portFree(port int) bool {
	ln, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", port))
	if err != nil {
		return false
	}
	_ = ln.Close()
	return true
}

func nextFreePort(start, end int) (int, bool) {
	for port := start; port <= end; port++ {
		if portFree(port) {
			return port, true
		}
	}
	return 0, false
}

func (m *opencodeManager) info() ocInfo {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.infoData != nil {
		return *m.infoData
	}
	return ocInfo{Hostname: hostname()}
}

func (m *opencodeManager) stop() {
	m.stopInternal()
}

func (m *opencodeManager) stopInternal() {
	m.mu.Lock()
	cmd := m.cmd
	info := m.infoData
	m.cmd = nil
	m.infoData = nil
	m.mu.Unlock()

	// opencode CLI 启动后会派生真正的 `serve --service` 进程，启动器本身可能已经退出。
	// /api/info 返回的 pid 才是实际服务进程，优先按它杀整棵进程树。
	if info != nil && info.Pid > 0 {
		if err := killProcessTree(info.Pid); err != nil {
			fmt.Printf("!! 关闭 opencode 失败: %v\n", err)
		}
	}
	if cmd != nil && cmd.Process != nil {
		if info == nil || info.Pid != cmd.Process.Pid {
			_ = killProcessTree(cmd.Process.Pid)
		}
		_ = cmd.Process.Kill()
		go cmd.Wait()
	}
}

func hostname() string {
	h, err := os.Hostname()
	if err != nil {
		return "pc"
	}
	return strings.Split(h, ".")[0]
}

func itoa(i int) string {
	return fmt.Sprintf("%d", i)
}

func randomToken(n int) string {
	b := make([]byte, n)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	return hex.EncodeToString(b)
}

// ---- 配置持久化 ----

type bridgeConfig struct {
	Token string `json:"token"`
}

func loadConfig(path string) *bridgeConfig {
	data, err := os.ReadFile(path)
	if err == nil {
		var c bridgeConfig
		if json.Unmarshal(data, &c) == nil && c.Token != "" {
			return &c
		}
	}
	return &bridgeConfig{}
}

func saveConfig(path string, c *bridgeConfig) {
	data, _ := json.MarshalIndent(c, "", "  ")
	_ = os.WriteFile(path, data, 0600)
}

// ---- 局域网 IP ----

func lanIPs() []string {
	var out []string
	ifaces, err := net.Interfaces()
	if err != nil {
		return nil
	}
	for _, ifc := range ifaces {
		if ifc.Flags&net.FlagUp == 0 || ifc.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, _ := ifc.Addrs()
		for _, a := range addrs {
			if ipnet, ok := a.(*net.IPNet); ok {
				ip4 := ipnet.IP.To4()
				if ip4 != nil && !ip4.IsLoopback() {
					out = append(out, ip4.String())
				}
			}
		}
	}
	if out == nil {
		out = append(out, "127.0.0.1")
	}
	return out
}

// hideWindow 让子进程不弹窗（Windows 专属，其他平台为空实现）。
func hideWindow() *syscall.SysProcAttr {
	return hideWindowAttr()
}

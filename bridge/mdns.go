package main

import (
	"fmt"
	"time"

	"github.com/grandcat/zeroconf"
)

// startMdns 在局域网广播 _ocbridge._tcp，iOS App 用 Bonjour 自动发现。
func startMdns(hostname string, port int, name string) {
	go func() {
		for {
			server, err := zeroconf.Register(
				hostname,            // 实例名
				"_ocbridge._tcp",    // 服务类型
				"local.",            // 域
				port,                // 端口
				[]string{"v=" + bridgeVersion}, // TXT
				nil,
			)
			if err == nil {
				_ = server
				fmt.Printf("✔ mDNS 已广播: %s._ocbridge._tcp (端口 %d)\n", hostname, port)
				select {} // 常驻；进程退出时自然结束
			}
			time.Sleep(5 * time.Second) // 失败重试
		}
	}()
}

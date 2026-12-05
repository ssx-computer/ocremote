package main

import (
	"fmt"
	"net/http"
	"net/http/httputil"
	"net/url"
	"strings"
)

// proxyToOpencode 把请求原样转发给本机的 opencode serve，并注入 Basic Auth。
// SSE (/api/event) 使用 FlushInterval=-1 保证逐事件推送给手机。
func (s *bridgeServer) proxyToOpencode(w http.ResponseWriter, r *http.Request) {
	pw := s.oc.currentPassword()

	target := &url.URL{Scheme: "http", Host: fmt.Sprintf("127.0.0.1:%d", s.oc.opts.Port)}
	proxy := &httputil.ReverseProxy{
		Rewrite: func(pr *httputil.ProxyRequest) {
			pr.SetURL(target)
			pr.Out.Host = target.Host
			// 清掉手机端的 Bearer Token，换成 opencode 的 Basic Auth
			pr.Out.Header.Del("Authorization")
			if pw != "" {
				pr.Out.SetBasicAuth("opencode", pw)
			}
		},
		FlushInterval: -1, // 关键：SSE 流式透传
	}

	// 大文件（fs/read）不设超时，其余请求由 opencode 自行处理
	if isUploadOrLongLived(r) {
		// WebSocket / SSE / 文件流
	}
	proxy.ServeHTTP(w, r)
}

func isUploadOrLongLived(r *http.Request) bool {
	p := r.URL.Path
	return strings.Contains(p, "/event") || strings.Contains(p, "/fs/read") || strings.Contains(p, "/pty")
}

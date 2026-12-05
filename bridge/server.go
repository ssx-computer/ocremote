package main

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"net"
	"net/http"
)

type bridgeServer struct {
	cfg    *bridgeConfig
	oc     *opencodeManager
	pairer *pairer
	opts   bridgeOptions
	srv    *http.Server
}

type bridgeOptions struct {
	Host string
	Port int
}

type manifest struct {
	Name    string `json:"name"`
	Version string `json:"version"`
	Brand   string `json:"brand"`
}

func newBridgeServer(cfg *bridgeConfig, oc *opencodeManager, p *pairer, o bridgeOptions) *bridgeServer {
	s := &bridgeServer{cfg: cfg, oc: oc, pairer: p, opts: o}
	mux := http.NewServeMux()

	// 无需认证的发现端点
	mux.HandleFunc("GET /manifest", s.handleManifest)
	mux.HandleFunc("POST /pair", s.handlePair)
	// Token 健康检查（App 启动时快速验证）
	mux.HandleFunc("GET /whoami", s.auth(s.handleWhoami))

	// 其余 /api/* 全部代理给 opencode
	mux.Handle("/api/", s.auth(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		s.proxyToOpencode(w, r)
	})))

	s.srv = &http.Server{
		Addr:    net.JoinHostPort(o.Host, itoa(o.Port)),
		Handler: logRequests(mux),
	}
	return s
}

func (s *bridgeServer) start() error {
	return s.srv.ListenAndServe()
}

func (s *bridgeServer) shutdown(ctx context.Context) {
	_ = s.srv.Shutdown(ctx)
}

// auth 校验 App Token（Bearer）。
func (s *bridgeServer) auth(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		token := r.Header.Get("Authorization")
		if len(token) > 7 && token[:7] == "Bearer " {
			token = token[7:]
		}
		if token == "" {
			// 允许 ?token= 查询参数（SSE 等场景的备用方式）
			token = r.URL.Query().Get("token")
		}
		if subtle.ConstantTimeCompare([]byte(token), []byte(s.cfg.Token)) != 1 {
			writeJSON(w, 401, map[string]any{"_tag": "UnauthorizedError", "message": "invalid token"})
			return
		}
		next(w, r)
	}
}

func (s *bridgeServer) handleManifest(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, 200, manifest{
		Name:    srvName(hostname()),
		Version: bridgeVersion,
		Brand:   "ocbridge",
	})
}

func (s *bridgeServer) handleWhoami(w http.ResponseWriter, r *http.Request) {
	info := s.oc.info()
	writeJSON(w, 200, map[string]any{
		"ok":        true,
		"opencode":  info.Version,
		"bridge":    bridgeVersion,
		"directory": s.oc.opts.Dir,
	})
}

// handlePair: App 提交 6 位配对码换 Token。
func (s *bridgeServer) handlePair(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Code string `json:"code"`
		Name string `json:"name"`
	}
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
		writeJSON(w, 400, map[string]any{"_tag": "InvalidRequestError", "message": "bad json"})
		return
	}
	if !s.pairer.try(body.Code) {
		writeJSON(w, 401, map[string]any{"_tag": "UnauthorizedError", "message": "配对码错误或已过期"})
		return
	}
	info := s.oc.info()
	writeJSON(w, 200, map[string]any{
		"token":     s.cfg.Token,
		"name":      srvName(info.Hostname),
		"version":   info.Version,
		"directory": s.oc.opts.Dir,
	})
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

// logRequests 简要打印经过的请求，方便用户看到 App 的活动。
func logRequests(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/manifest" { // 发现探测太频繁，不打日志
			next.ServeHTTP(w, r)
			return
		}
		next.ServeHTTP(w, r)
	})
}

func srvName(host string) string {
	return host + " · opencode"
}

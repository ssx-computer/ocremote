package main

import (
	"crypto/rand"
	"crypto/subtle"
	"fmt"
	"sync"
	"time"
)

// pairer 管理一次性配对码：App 输入 6 位数字换 Token。
type pairer struct {
	mu       sync.Mutex
	code     string
	expireAt time.Time
	attempts int
	ttl      time.Duration
}

func newPairer(ttl time.Duration) *pairer {
	p := &pairer{ttl: ttl}
	p.regenerate()
	return p
}

func (p *pairer) regenerate() {
	b := make([]byte, 3)
	_, _ = rand.Read(b)
	n := (int(b[0])<<16 | int(b[1])<<8 | int(b[2])) % 1000000
	p.code = pad6(n)
	p.expireAt = time.Now().Add(p.ttl)
	p.attempts = 0
}

func pad6(n int) string {
	return fmt.Sprintf("%06d", n)
}

func (p *pairer) current() string {
	p.mu.Lock()
	defer p.mu.Unlock()
	if time.Now().After(p.expireAt) {
		p.regenerate()
	}
	return p.code
}

// try 检查配对码。成功返回 true；错误尝试达 5 次或过期则作废并换新码。
func (p *pairer) try(input string) bool {
	p.mu.Lock()
	defer p.mu.Unlock()
	if time.Now().After(p.expireAt) {
		return false
	}
	if subtle.ConstantTimeCompare([]byte(p.code), []byte(input)) == 1 {
		return true
	}
	p.attempts++
	if p.attempts >= 5 {
		p.regenerate()
	}
	return false
}

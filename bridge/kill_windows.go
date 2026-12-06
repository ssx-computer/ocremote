//go:build windows

package main

import "fmt"

const processTerminate = 0x0001

var (
	procOpenProcess      = kernel32.NewProc("OpenProcess")
	procTerminateProcess = kernel32.NewProc("TerminateProcess")
	procCloseHandle      = kernel32.NewProc("CloseHandle")
)

// terminatePID 直接调用 Win32 API，避免 GUI 进程里 taskkill 被安全策略拒绝。
func terminatePID(pid int) error {
	h, _, _ := procOpenProcess.Call(processTerminate, 0, uintptr(pid))
	if h == 0 {
		return fmt.Errorf("OpenProcess(%d) 失败", pid)
	}
	defer procCloseHandle.Call(h)
	r, _, _ := procTerminateProcess.Call(h, 1)
	if r == 0 {
		return fmt.Errorf("TerminateProcess(%d) 失败", pid)
	}
	return nil
}

func killProcessTree(pid int) error {
	return terminatePID(pid)
}

//go:build !windows

package main

import "errors"

func defaultGUIMode() bool { return false }

func prepareGUI() error { return nil }

func runGUI(a *guiApp) error {
	return errors.New("原生 GUI 仅支持 Windows")
}

func setAutostart(enabled bool, dir string) error {
	return errors.New("开机自启仅支持 Windows")
}

func isAutostartEnabled() (bool, error) {
	return false, errors.New("开机自启仅支持 Windows")
}

func showFatalGUI(message string) {}

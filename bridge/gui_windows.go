//go:build windows

package main

import (
	"context"
	_ "embed"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
	"unicode/utf16"
	"unsafe"
)

//go:embed assets/ocbridge.ico
var trayIconBytes []byte

var (
	user32   = syscall.NewLazyDLL("user32.dll")
	kernel32 = syscall.NewLazyDLL("kernel32.dll")
	shell32  = syscall.NewLazyDLL("shell32.dll")
	advapi32 = syscall.NewLazyDLL("advapi32.dll")
	gdi32    = syscall.NewLazyDLL("gdi32.dll")

	procRegisterClassEx     = user32.NewProc("RegisterClassExW")
	procCreateWindowEx      = user32.NewProc("CreateWindowExW")
	procDefWindowProc       = user32.NewProc("DefWindowProcW")
	procGetMessage          = user32.NewProc("GetMessageW")
	procTranslateMessage    = user32.NewProc("TranslateMessage")
	procDispatchMessage     = user32.NewProc("DispatchMessageW")
	procPostQuitMessage     = user32.NewProc("PostQuitMessage")
	procShowWindow          = user32.NewProc("ShowWindow")
	procUpdateWindow        = user32.NewProc("UpdateWindow")
	procSetForegroundWindow = user32.NewProc("SetForegroundWindow")
	procGetCursorPos        = user32.NewProc("GetCursorPos")
	procLoadCursor          = user32.NewProc("LoadCursorW")
	procLoadImage           = user32.NewProc("LoadImageW")
	procDestroyIcon         = user32.NewProc("DestroyIcon")
	procSetTimer            = user32.NewProc("SetTimer")
	procKillTimer           = user32.NewProc("KillTimer")
	procMessageBox          = user32.NewProc("MessageBoxW")
	procGetDlgItem          = user32.NewProc("GetDlgItem")
	procSetWindowText       = user32.NewProc("SetWindowTextW")
	procSendMessage         = user32.NewProc("SendMessageW")
	procCreateFont          = gdi32.NewProc("CreateFontW")

	procCreatePopupMenu = user32.NewProc("CreatePopupMenu")
	procAppendMenu      = user32.NewProc("AppendMenuW")
	procTrackPopupMenu  = user32.NewProc("TrackPopupMenu")
	procDestroyMenu     = user32.NewProc("DestroyMenu")

	procOpenClipboard    = user32.NewProc("OpenClipboard")
	procCloseClipboard   = user32.NewProc("CloseClipboard")
	procEmptyClipboard   = user32.NewProc("EmptyClipboard")
	procGlobalAlloc      = kernel32.NewProc("GlobalAlloc")
	procGlobalLock       = kernel32.NewProc("GlobalLock")
	procGlobalUnlock     = kernel32.NewProc("GlobalUnlock")
	procSetClipboardData = user32.NewProc("SetClipboardData")

	procShellNotifyIcon = shell32.NewProc("Shell_NotifyIconW")

	procRegOpenKey     = advapi32.NewProc("RegOpenKeyExW")
	procRegCloseKey    = advapi32.NewProc("RegCloseKey")
	procRegQueryValue  = advapi32.NewProc("RegQueryValueExW")
	procRegSetValue    = advapi32.NewProc("RegSetValueExW")
	procRegDeleteValue = advapi32.NewProc("RegDeleteValueW")
	procCreateMutex    = kernel32.NewProc("CreateMutexW")
	procGetLastError   = kernel32.NewProc("GetLastError")
)

const (
	wmCreate       = 0x0001
	wmDestroy      = 0x0002
	wmCommand      = 0x0111
	wmTimer        = 0x0113
	wmClose        = 0x0010
	wmRButtonUp    = 0x0205
	wmLDoubleClick = 0x0203
	wmSetFont      = 0x0030
	wmApp          = 0x8000
	trayCallback   = wmApp + 1

	wsOverlappedWindow = 0x00CF0000
	wsChild            = 0x40000000
	wsVisible          = 0x10000000
	bsPushButton       = 0
	ssLeft             = 0

	swHide = 0
	swShow = 5

	nimAdd     = 0
	nimModify  = 1
	nimDelete  = 2
	nifMessage = 0x00000001
	nifIcon    = 0x00000002
	nifTip     = 0x00000004
	nifInfo    = 0x00000010

	tpmRightButton = 0x0002
	tpmReturnCmd   = 0x0100
	mfString       = 0x0000

	imageIcon      = 1
	lrLoadFromFile = 0x0010

	mbOK            = 0x00000000
	mbYesNo         = 0x00000004
	mbIconError     = 0x00000010
	mbIconQuestion  = 0x00000020
	mbIconInfo      = 0x00000040
	mbDefButton2    = 0x00000100
	mbSetForeground = 0x00010000
	idYes           = 6

	cfUnicodeText = 13
	gmemMoveable  = 0x0002

	hkeyCurrentUser    = uintptr(0x80000001)
	keyRead            = 0x20019
	keyWrite           = 0x20006
	regSZ              = 1
	errorAlreadyExists = 183
)

const (
	menuShow = iota + 1
	menuCopy
	menuRestart
	menuAutostart
	menuExit

	panelHeader = 99
	panelStatic = 100
	btnCopy     = 2001
	btnRestart  = 2002
	btnAuto     = 2003
	btnRefresh  = 2004
	btnExit     = 2005

	trayTimerID = 1
)

type wndClassEx struct {
	Size       uint32
	Style      uint32
	WndProc    uintptr
	ClsExtra   uint32
	WndExtra   uint32
	Instance   uintptr
	Icon       uintptr
	Cursor     uintptr
	Background uintptr
	MenuName   *uint16
	ClassName  *uint16
	IconSm     uintptr
}

type point struct {
	X int32
	Y int32
}

type msg struct {
	HWnd    uintptr
	Message uint32
	WParam  uintptr
	LParam  uintptr
	Time    uint32
	Pt      point
	Private uint32
}

type guid struct {
	Data1 uint32
	Data2 uint16
	Data3 uint16
	Data4 [8]byte
}

type notifyIconData struct {
	Size             uint32
	HWnd             uintptr
	UID              uint32
	Flags            uint32
	CallbackMessage  uint32
	Icon             uintptr
	Tip              [128]uint16
	State            uint32
	StateMask        uint32
	Info             [256]uint16
	TimeoutOrVersion uint32
	InfoTitle        [64]uint16
	InfoFlags        uint32
	GUIDItem         guid
	BalloonIcon      uintptr
}

var (
	trayClassAtom  uintptr
	panelClassAtom uintptr
	trayWnd        uintptr
	panelWnd       uintptr
	trayIcon       uintptr
	hInstance      uintptr
	wndProcCB      uintptr
	app            *guiApp
	logFile        *os.File
	panelFont      uintptr
	headerFont     uintptr
)

func defaultGUIMode() bool { return true }

func prepareGUI() error {
	// 无控制台窗口时，把原本的 stdout/stderr 写入日志文件，便于排错。
	base := os.Getenv("LOCALAPPDATA")
	if base == "" {
		home, _ := os.UserHomeDir()
		base = filepath.Join(home, "AppData", "Local")
	}
	dir := filepath.Join(base, "OpenCodeRemote")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	f, err := os.OpenFile(filepath.Join(dir, "ocbridge.log"), os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o644)
	if err != nil {
		return err
	}
	logFile = f
	os.Stdout = f
	os.Stderr = f
	return nil
}

// runGUI 启动 Windows 原生托盘和控制面板，消息循环退出后返回。
func runGUI(a *guiApp) error {
	if a == nil {
		return errors.New("GUI 上下文为空")
	}
	app = a
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()

	// 单实例保护：重复自启时只提示，不开第二个服务。
	name, _ := syscall.UTF16PtrFromString("OpenCodeRemote.ocbridge.single")
	mutex, _, _ := procCreateMutex.Call(0, 1, uintptr(unsafe.Pointer(name)))
	if mutex != 0 {
		last, _, _ := procGetLastError.Call()
		if last == errorAlreadyExists {
			messageBox(0, "OpenCode Remote 已经在运行。\n请在系统托盘中查看状态。", "ocbridge", mbIconInfo)
			return nil
		}
	}
	_ = mutex

	iconPath, err := ensureIconFile()
	if err != nil {
		return err
	}

	hInstance, _, _ = procGetModuleHandle.Call(0)
	wndProcCB = syscall.NewCallback(wndProc)

	trayClass, _ := syscall.UTF16PtrFromString("OcbridgeTrayClass")
	panelClass, _ := syscall.UTF16PtrFromString("OcbridgePanelClass")
	cursor, _, _ := procLoadCursor.Call(0, 32512) // IDC_ARROW

	trayClassAtom, _, _ = procRegisterClassEx.Call(uintptr(unsafe.Pointer(&wndClassEx{
		Size:       uint32(unsafe.Sizeof(wndClassEx{})),
		WndProc:    wndProcCB,
		Instance:   hInstance,
		Cursor:     cursor,
		Background: 5,
		ClassName:  trayClass,
	})))
	panelClassAtom, _, _ = procRegisterClassEx.Call(uintptr(unsafe.Pointer(&wndClassEx{
		Size:       uint32(unsafe.Sizeof(wndClassEx{})),
		WndProc:    wndProcCB,
		Instance:   hInstance,
		Cursor:     cursor,
		Background: 5,
		ClassName:  panelClass,
	})))
	if trayClassAtom == 0 || panelClassAtom == 0 {
		return errors.New("注册窗口类失败")
	}

	trayWnd = createWindow(trayClass, "ocbridge tray", wsOverlappedWindow, 0, 0, 0, 0)
	if trayWnd == 0 {
		return errors.New("创建托盘窗口失败")
	}
	procShowWindow.Call(trayWnd, swHide)

	iconPathPtr, _ := syscall.UTF16PtrFromString(iconPath)
	trayIcon, _, _ = procLoadImage.Call(0, uintptr(unsafe.Pointer(iconPathPtr)), imageIcon, 0, 0, lrLoadFromFile)
	if trayIcon == 0 {
		return errors.New("加载托盘图标失败: " + iconPath)
	}
	addTrayIcon()
	updateTray()

	// 10 秒刷新托盘提示和控制面板状态。
	procSetTimer.Call(trayWnd, trayTimerID, 10000, 0)
	defer procKillTimer.Call(trayWnd, trayTimerID)

	var m msg
	for {
		ret, _, _ := procGetMessage.Call(uintptr(unsafe.Pointer(&m)), 0, 0, 0)
		if ret == 0 {
			break
		}
		if int32(ret) == -1 {
			return errors.New("Windows 消息循环错误")
		}
		procTranslateMessage.Call(uintptr(unsafe.Pointer(&m)))
		procDispatchMessage.Call(uintptr(unsafe.Pointer(&m)))
	}

	removeTrayIcon()
	if trayIcon != 0 {
		procDestroyIcon.Call(trayIcon)
	}
	if logFile != nil {
		_ = logFile.Close()
	}
	return nil
}

func createWindow(className *uint16, title string, style uint32, x, y, w, h int32) uintptr {
	t, _ := syscall.UTF16PtrFromString(title)
	hwnd, _, _ := procCreateWindowEx.Call(0, uintptr(unsafe.Pointer(className)), uintptr(unsafe.Pointer(t)),
		uintptr(style), uintptr(x), uintptr(y), uintptr(w), uintptr(h), 0, 0, hInstance, 0)
	return hwnd
}

func wndProc(hwnd uintptr, message uint32, wParam, lParam uintptr) uintptr {
	switch message {
	case wmCreate:
		return 0

	case trayCallback:
		switch lParam {
		case wmRButtonUp:
			showTrayMenu(hwnd)
			return 0
		case wmLDoubleClick:
			showPanel()
			return 0
		}

	case wmTimer:
		if wParam == trayTimerID {
			updateTray()
			if panelWnd != 0 {
				updatePanel()
			}
		}
		return 0

	case wmCommand:
		cmd := int32(wParam & 0xffff)
		switch cmd {
		case menuCopy, btnCopy:
			code := currentCode()
			if copyToClipboard(hwnd, code) {
				showBalloon("配对码已复制", code)
			} else {
				messageBox(hwnd, "复制失败，请打开控制面板手动查看配对码。", "ocbridge", mbIconError)
			}
		case menuRestart, btnRestart:
			go func() {
				if app != nil && app.oc != nil {
					app.oc.stop()
					_ = app.oc.ensureRunning(context.Background())
				}
			}()
			showBalloon("正在重启", "opencode 即将重新就绪")
		case menuAutostart, btnAuto:
			enabled, _ := isAutostartEnabled()
			if err := setAutostart(!enabled, currentDir()); err != nil {
				messageBox(hwnd, "切换开机自启失败："+err.Error(), "ocbridge", mbIconError)
			} else {
				showBalloon("开机自启", map[bool]string{true: "已开启", false: "已关闭"}[!enabled])
			}
		case menuShow:
			showPanel()
		case btnRefresh:
			updateTray()
			updatePanel()
		case menuExit, btnExit:
			exitGUI(hwnd)
		}
		return 0

	case wmClose:
		if hwnd == panelWnd {
			procShowWindow.Call(hwnd, swHide)
			return 0
		}

	case wmDestroy:
		if hwnd == trayWnd {
			procPostQuitMessage.Call(0)
		}
	}

	ret, _, _ := procDefWindowProc.Call(hwnd, uintptr(message), wParam, lParam)
	return ret
}

func makeFont(height int32, bold bool) uintptr {
	name, _ := syscall.UTF16PtrFromString("Segoe UI")
	weight := uintptr(400)
	if bold {
		weight = 700
	}
	font, _, _ := procCreateFont.Call(
		uintptr(height), 0, 0, 0, weight, 0, 0, 0, 1, 0, 0, 0, 0, uintptr(unsafe.Pointer(name)),
	)
	return font
}

func buildPanel(hwnd uintptr) {
	if panelFont == 0 {
		panelFont = makeFont(-15, false)
		headerFont = makeFont(-21, true)
	}
	createControl := func(class string, text string, style uint32, id int32, x, y, w, h int32) uintptr {
		c, _ := syscall.UTF16PtrFromString(class)
		t, _ := syscall.UTF16PtrFromString(text)
		ctrl, _, _ := procCreateWindowEx.Call(0, uintptr(unsafe.Pointer(c)), uintptr(unsafe.Pointer(t)),
			uintptr(style|wsChild|wsVisible), uintptr(x), uintptr(y), uintptr(w), uintptr(h), hwnd, uintptr(id), hInstance, 0)
		if ctrl != 0 {
			font := panelFont
			if id == panelHeader {
				font = headerFont
			}
			procSendMessage.Call(ctrl, wmSetFont, font, 1)
		}
		return ctrl
	}
	createControl("Static", "OpenCode Remote", ssLeft, panelHeader, 18, 12, 420, 30)
	createControl("Static", "", ssLeft, panelStatic, 18, 50, 420, 122)
	createControl("Static", "", 0x10, 0, 18, 178, 420, 2) // SS_ETCHEDHORZ
	createControl("Button", "复制配对码", bsPushButton, btnCopy, 18, 198, 132, 34)
	createControl("Button", "重启 opencode", bsPushButton, btnRestart, 162, 198, 132, 34)
	createControl("Button", "开机自启", bsPushButton, btnAuto, 306, 198, 132, 34)
	createControl("Button", "刷新", bsPushButton, btnRefresh, 18, 242, 132, 34)
	createControl("Button", "退出", bsPushButton, btnExit, 306, 242, 132, 34)
}

func showPanel() {
	if panelWnd == 0 {
		panelClass, _ := syscall.UTF16PtrFromString("OcbridgePanelClass")
		panelWnd = createWindow(panelClass, "OpenCode Remote · 控制面板", wsOverlappedWindow, 200, 200, 470, 310)
		if panelWnd != 0 {
			// 控件必须在窗口句柄返回后创建：WM_CREATE 时 panelWnd 尚未赋值。
			buildPanel(panelWnd)
		}
	}
	procShowWindow.Call(panelWnd, swShow)
	procUpdateWindow.Call(panelWnd)
	procSetForegroundWindow.Call(panelWnd)
	updatePanel()
}

func showTrayMenu(hwnd uintptr) {
	var p point
	procGetCursorPos.Call(uintptr(unsafe.Pointer(&p)))
	procSetForegroundWindow.Call(hwnd)

	menu, _, _ := procCreatePopupMenu.Call()
	if menu == 0 {
		return
	}
	defer procDestroyMenu.Call(menu)

	appendMenu := func(id int32, text string) {
		t, _ := syscall.UTF16PtrFromString(text)
		procAppendMenu.Call(menu, mfString, uintptr(id), uintptr(unsafe.Pointer(t)))
	}
	autoText := "开启开机自启"
	if enabled, _ := isAutostartEnabled(); enabled {
		autoText = "关闭开机自启"
	}
	appendMenu(menuShow, "打开控制面板")
	appendMenu(menuCopy, "复制配对码 "+currentCode())
	appendMenu(menuRestart, "重启 opencode")
	appendMenu(menuAutostart, autoText)
	appendMenu(menuExit, "退出")

	cmd, _, _ := procTrackPopupMenu.Call(menu, tpmRightButton|tpmReturnCmd, uintptr(p.X), uintptr(p.Y), 0, hwnd, 0)
	if cmd != 0 {
		// 直接在这里处理，避免菜单销毁后的焦点竞争。
		handleCommand(int32(cmd), hwnd)
	}
	procPostMessage.Call(hwnd, 0x0178, 0, 0) // WM_NULL
}

func handleCommand(cmd int32, hwnd uintptr) {
	switch cmd {
	case menuShow:
		showPanel()
	case menuCopy, btnCopy:
		code := currentCode()
		if copyToClipboard(hwnd, code) {
			showBalloon("配对码已复制", code)
		}
	case menuRestart, btnRestart:
		go func() {
			if app != nil && app.oc != nil {
				app.oc.stop()
				_ = app.oc.ensureRunning(context.Background())
			}
		}()
	case menuAutostart, btnAuto:
		enabled, _ := isAutostartEnabled()
		_ = setAutostart(!enabled, currentDir())
	case menuExit, btnExit:
		exitGUI(hwnd)
	}
}

func exitGUI(hwnd uintptr) {
	answer := messageBox(hwnd, "确定退出 OpenCode Remote 吗？\n退出后手机将无法连接。", "OpenCode Remote",
		mbYesNo|mbIconQuestion|mbDefButton2|mbSetForeground)
	if answer != idYes {
		return
	}
	if app != nil && app.onExit != nil {
		app.onExit()
	}
	removeTrayIcon()
	procPostQuitMessage.Call(0)
}

func addTrayIcon() {
	nid := notifyIconData{
		Size:            uint32(unsafe.Sizeof(notifyIconData{})),
		HWnd:            trayWnd,
		UID:             1,
		Flags:           nifMessage | nifIcon | nifTip,
		CallbackMessage: trayCallback,
		Icon:            trayIcon,
	}
	copy(nid.Tip[:], utf16.Encode([]rune("OpenCode Remote")))
	procShellNotifyIcon.Call(nimAdd, uintptr(unsafe.Pointer(&nid)))
}

func updateTray() {
	if trayWnd == 0 || trayIcon == 0 {
		return
	}
	nid := notifyIconData{
		Size:  uint32(unsafe.Sizeof(notifyIconData{})),
		HWnd:  trayWnd,
		UID:   1,
		Flags: nifTip,
	}
	copy(nid.Tip[:], utf16.Encode([]rune("ocbridge · 配对码 "+currentCode())))
	procShellNotifyIcon.Call(nimModify, uintptr(unsafe.Pointer(&nid)))
}

func showBalloon(title, text string) {
	if trayWnd == 0 {
		return
	}
	nid := notifyIconData{
		Size:  uint32(unsafe.Sizeof(notifyIconData{})),
		HWnd:  trayWnd,
		UID:   1,
		Flags: nifInfo,
	}
	copy(nid.Info[:], utf16.Encode([]rune(text)))
	copy(nid.InfoTitle[:], utf16.Encode([]rune(title)))
	nid.TimeoutOrVersion = 5000
	procShellNotifyIcon.Call(nimModify, uintptr(unsafe.Pointer(&nid)))
}

func removeTrayIcon() {
	if trayWnd == 0 {
		return
	}
	nid := notifyIconData{Size: uint32(unsafe.Sizeof(notifyIconData{})), HWnd: trayWnd, UID: 1}
	procShellNotifyIcon.Call(nimDelete, uintptr(unsafe.Pointer(&nid)))
}

func updatePanel() {
	if panelWnd == 0 || app == nil {
		return
	}
	h, _, _ := procGetDlgItem.Call(panelWnd, panelStatic)
	if h == 0 {
		return
	}
	autoText := "关闭"
	if enabled, _ := isAutostartEnabled(); enabled {
		autoText = "开启"
	}
	version := "未知"
	if app.oc != nil {
		version = app.oc.info().Version
	}
	status := fmt.Sprintf(
		"状态：运行中\r\n配对码：%s\r\n端口：%d\r\nopencode：v%s\r\n工作区：%s\r\n开机自启：%s",
		currentCode(), app.port, version, app.dir, autoText,
	)
	t, _ := syscall.UTF16PtrFromString(status)
	procSetWindowText.Call(h, uintptr(unsafe.Pointer(t)))
}

func currentCode() string {
	if app != nil && app.pairer != nil {
		return app.pairer.current()
	}
	return "------"
}

func currentDir() string {
	if app != nil && app.dir != "" {
		return app.dir
	}
	dir, _ := os.Getwd()
	return dir
}

func copyToClipboard(hwnd uintptr, text string) bool {
	if text == "" {
		return false
	}
	if r, _, _ := procOpenClipboard.Call(hwnd); r == 0 {
		return false
	}
	defer procCloseClipboard.Call()
	procEmptyClipboard.Call()

	data := utf16.Encode(append([]rune(text), 0))
	size := uintptr(len(data) * 2)
	h, _, _ := procGlobalAlloc.Call(gmemMoveable, size)
	if h == 0 {
		return false
	}
	p, _, _ := procGlobalLock.Call(h)
	if p == 0 {
		return false
	}
	copy(unsafe.Slice((*uint16)(unsafe.Pointer(p)), len(data)), data)
	procGlobalUnlock.Call(h)
	r, _, _ := procSetClipboardData.Call(cfUnicodeText, h)
	return r != 0
}

func messageBox(hwnd uintptr, text, caption string, flags uint32) uintptr {
	t, _ := syscall.UTF16PtrFromString(text)
	c, _ := syscall.UTF16PtrFromString(caption)
	r, _, _ := procMessageBox.Call(hwnd, uintptr(unsafe.Pointer(t)), uintptr(unsafe.Pointer(c)), uintptr(flags|mbSetForeground))
	return r
}

func showFatalGUI(message string) {
	if defaultGUIMode() {
		messageBox(0, message, "ocbridge 启动失败", mbIconError)
	}
}

// ensureIconFile 将内嵌图标释放到固定目录，供托盘加载。
func ensureIconFile() (string, error) {
	base := os.Getenv("LOCALAPPDATA")
	if base == "" {
		home, _ := os.UserHomeDir()
		base = filepath.Join(home, "AppData", "Local")
	}
	dir := filepath.Join(base, "OpenCodeRemote")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return "", err
	}
	path := filepath.Join(dir, "ocbridge.ico")
	if err := os.WriteFile(path, trayIconBytes, 0o644); err != nil {
		return "", err
	}
	return path, nil
}

// ---- 开机自启：HKCU\Software\Microsoft\Windows\CurrentVersion\Run ----

func startupCommand(dir string) string {
	exe, err := os.Executable()
	if err != nil {
		exe = "ocbridge.exe"
	}
	if dir == "" {
		dir = currentDir()
	}
	return fmt.Sprintf("\"%s\" -silent -dir \"%s\"", exe, dir)
}

func openRunKey(write bool) (uintptr, error) {
	name, _ := syscall.UTF16PtrFromString(`Software\Microsoft\Windows\CurrentVersion\Run`)
	var key uintptr
	access := uintptr(keyRead)
	if write {
		access = keyRead | keyWrite
	}
	ret, _, err := procRegOpenKey.Call(hkeyCurrentUser, uintptr(unsafe.Pointer(name)), 0, access, uintptr(unsafe.Pointer(&key)))
	if ret != 0 {
		return 0, fmt.Errorf("打开注册表失败: %v", err)
	}
	return key, nil
}

func isAutostartEnabled() (bool, error) {
	value, err := readRunValue()
	if err != nil {
		return false, err
	}
	return strings.Contains(strings.ToLower(value), "ocbridge.exe"), nil
}

func readRunValue() (string, error) {
	key, err := openRunKey(false)
	if err != nil {
		return "", err
	}
	defer procRegCloseKey.Call(key)

	name, _ := syscall.UTF16PtrFromString("OpenCodeRemote")
	buf := make([]byte, 8192)
	size := uint32(len(buf))
	var typ uint32
	ret, _, err := procRegQueryValue.Call(key, uintptr(unsafe.Pointer(name)), 0,
		uintptr(unsafe.Pointer(&typ)), uintptr(unsafe.Pointer(&buf[0])), uintptr(unsafe.Pointer(&size)))
	if ret != 0 {
		return "", fmt.Errorf("读取自启项失败: %v", err)
	}
	u16s := make([]uint16, size/2)
	for i := range u16s {
		u16s[i] = *(*uint16)(unsafe.Pointer(&buf[i*2]))
	}
	return string(utf16.Decode(u16s)), nil
}

func setAutostart(enabled bool, dir string) error {
	key, err := openRunKey(true)
	if err != nil {
		return err
	}
	defer procRegCloseKey.Call(key)

	name, _ := syscall.UTF16PtrFromString("OpenCodeRemote")
	if !enabled {
		ret, _, err := procRegDeleteValue.Call(key, uintptr(unsafe.Pointer(name)))
		if ret != 0 && ret != 2 { // 2 = ERROR_FILE_NOT_FOUND
			return fmt.Errorf("删除自启项失败: %v", err)
		}
		return nil
	}

	value := append(utf16.Encode([]rune(startupCommand(dir))), 0)
	ret, _, err := procRegSetValue.Call(key, uintptr(unsafe.Pointer(name)), 0, regSZ,
		uintptr(unsafe.Pointer(&value[0])), uintptr(len(value)*2))
	if ret != 0 {
		return fmt.Errorf("写入自启项失败: %v", err)
	}
	return nil
}

var procGetModuleHandle = kernel32.NewProc("GetModuleHandleW")
var procPostMessage = user32.NewProc("PostMessageW")

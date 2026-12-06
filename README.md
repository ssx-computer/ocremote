# OpenCode Remote — 用手机遥控电脑上的 opencode

一套「Go 桥接服务器 + 原生 iOS App」：

```
┌──────────┐   Wi-Fi / Tailscale   ┌──────────────┐   127.0.0.1    ┌────────────────┐
│  iPhone  │ ────────────────────▶ │ ocbridge(Go) │ ─────────────▶ │ opencode serve │
│ SwiftUI  │   HTTP + SSE + Token  │   端口 8790   │  反向代理+认证 │    端口 4096    │
└──────────┘                       └──────────────┘                └────────────────┘
```

- **ocbridge**（Go，跑在 PC 上）：自动拉起 `opencode serve` 并读取其随机密码，向局域网安全地暴露 API；mDNS 广播供手机自动发现；6 位配对码 + 长期 Token（保存在 `~/.ocbridge.json`，重启不变）。
- **iOS App**（SwiftUI 原生）：会话聊天（流式输出、中断、切模型/Agent）、权限审批弹窗、PC 文件浏览与源码阅读。

已针对 **opencode v2.4.3 实测调通**（会话/消息/SSE 流式/模型切换/文件读取/权限格式全部验证过）。

---

## 〇、IPA 已编译完成 ✅

`ipa-download/OpenCodeRemote.ipa` 就是编译好的安装包（ad-hoc 签名，**支持 iOS 15.0 及以上**，带自定义 App 图标）。
也可从 GitHub Actions 下载：<https://github.com/ssx-computer/ocremote/actions/runs/47630531616>

**v1.5 修正**：
- ✅ 文件页使用 **opencode 自己的工作区**（`GET /api/location`），不再使用 ocbridge 启动目录
- ✅ 工作区选择器列出 **opencode 全部项目 + 各会话工作区**（`/api/project` + `/api/session`），由用户选择
- ✅ 每个工作区单独记住浏览路径；切换到其它 Tab 再切回，仍停留在之前的目录
- ✅ 所有文件操作都带 `location[directory]`，目录项路径不会出现错误的 `..\` 相对路径

**v1.4 更新**：
- ✅ `ocbridge.exe` 退出时按实际 opencode service PID 调用 Win32 `TerminateProcess`，opencode 不再残留
- ✅ 文件页改为工作区浏览器，目录可逐级浏览
- ✅ 支持上传任意文件（原始字节写入）、下载/分享文件、新建 txt（可带初始内容），上传自动避让同名文件

**v1.3 修复**：
- ✅ 手机端问题弹窗“一闪而过”：根因是跨工作区时全局 `/api/form` 返回空，旧轮询把 SSE 刚弹出的问题覆盖掉。改为按会话查询 `/api/session/{id}/form`，并让 SSE 事件优先、轮询只补充不覆盖。

**v1.2 修复**：
- ✅ `question` 工具改为监听 `form.created/replied/cancelled` 实时事件，并保留轮询兜底；支持选项与自定义回答，提交失败保留问题并显示错误，取消会真正通知 opencode
- ✅ Markdown 原生块级渲染：标题、段落、无序/有序列表、引用、代码块（可复制）、分割线、表格，以及粗体/斜体/行内代码/链接

**v1.1 新增**：
- ✅ 支持 opencode 的 `question` 工具（弹窗表单问答，支持单选/多选/文本/布尔/数字）
- ✅ 会话工具栏「查看上下文」——展示 opencode 当前会话的完整上下文消息（可展开详情）
- ✅ 模型选择器按厂商分组 + 彩色provider徽章（会话列表/聊天气泡也有彩色标注）
- ✅ 新建会话可选择工作区（历史目录 + 手动输入绝对路径）
- ✅ 自定义 App 图标（渐变 + 终端 `>_`）

安装：AltStore / Sideloadly 侧载（免费 Apple ID 即可）；ad-hoc 签名有效期 7 天，到期重签或重新下载安装。首次安装需在 iPhone「设置 → 通用 → VPN与设备管理」中信任证书。

### 想要自己重新生成？两条路

> IPA 只能在 macOS + Xcode 上编译、签名生成，Windows 上无法产出。但不要求你有 Mac：

### 路线 A：GitHub Actions 云端编译（无需 Mac，推荐）

1. 把本项目 `ocremote/` **文件夹里的内容**（不是文件夹本身）上传到一个新的 GitHub 仓库（`公开仓库`免费额度充足）；
2. 进入仓库 → **Actions** 标签页 → 左侧找到 **Build OpenCode Remote IPA** → 右侧 **Run workflow** → 绿色按钮；
3. 等待约 3–8 分钟，构建完成后在本次运行页面最下方 **Artifacts** 处下载 `OpenCodeRemote-IPA`（zip 包，解开就是 `.ipa`）。

工程里已配好：`.github/workflows/build-ipa.yml` + `ios/ExportOptions.plist` + 共享 scheme，云端 Mac 会自动归档并导出 ad-hoc 签名 IPA。

### 路线 B：自己有 Mac

```bash
cd ios && chmod +x build-ipa.sh && ./build-ipa.sh
```
生成的 IPA 在 `ios/build/export/OpenCodeRemote.ipa`。

### 把 IPA 装到手机

- **Xcode**（路线 B）：Window → Devices and Simulators → 选中你的 iPhone → 点 + 添加 IPA；或 Xcode 直接 ⌘R 真机运行；
- **无 Xcode**：用 [AltStore](https://altstore.io) / [Sideloadly](https://sideloadly.io) 侧载（免费 Apple ID 即可；ad-hoc/个人签名 **7 天有效**，到期重签或重新下载安装）；
- **长期分发**：需要付费 Apple Developer 账号（$99/年）做 TestFlight 或 App Store 分发。

> ⚠️ 手机首次安装需在「设置 → 通用 → VPN与设备管理」中信任开发者证书。

---

## 一、PC 端：编译并运行 ocbridge

### Windows（GUI 静默模式）

Windows 版默认编译为无控制台窗口的 GUI 程序，运行后完全静默，只在系统托盘出现图标：

```bat
cd ocremote\bridge
go build -ldflags "-s -w -H=windowsgui" -o ocbridge.exe .
ocbridge.exe -silent -dir "C:\path\to\project"
```

- 双击托盘图标打开控制面板：显示配对码、端口、opencode 版本、工作区和自启状态
- 托盘右键菜单：复制配对码、重启 opencode、开启/关闭开机自启、退出
- 日志：`%LOCALAPPDATA%\OpenCodeRemote\ocbridge.log`
- 需要旧版控制台输出时用：`ocbridge.exe -gui=false`

也可直接用程序管理自启（写入当前用户的 Run 项）：

```bat
ocbridge.exe -install-autostart -dir "C:\path\to\project"
ocbridge.exe -uninstall-autostart
```

### macOS / Linux

```bash
cd ocremote/bridge
go build -ldflags "-s -w" -o ocbridge .
./ocbridge
```

启动后终端会显示：

```
✔ opencode v2.4.3 已就绪 (127.0.0.1:4096, 工作目录 ...)
──────────────────────────────────────────────
  ocbridge v1.0.0  —  opencode 远程遥控桥
──────────────────────────────────────────────
  本机局域网地址:
    http://192.168.x.x:8790
  ────────────────────────────────────────
  配对码:  687061   (有效期 15m)
```

### 常用参数

| 参数 | 说明 | 默认 |
|---|---|---|
| `-port` | 桥接监听端口 | 8790 |
| `-dir` | opencode 工作目录（即手机上会话的项目目录） | 当前目录 |
| `-oc-port` | opencode serve 端口 | 4096 |
| `-no-launch` | 不自动启动 opencode（要求已手动运行） | false |
| `-opencode` | opencode 可执行文件路径 | PATH 中的 `opencode` |
| `-token` | 固定 Token | 自动生成并持久化 |
| `-no-mdns` | 关闭 mDNS 广播 | false |
| `-pair-ttl` | 配对码有效期 | 15m |

> opencode serve 始终只绑定 127.0.0.1，对外只有一个带 Token 鉴权的 ocbridge 端口。opencode 掉线会自动重启（每 5s 健康检查）。如果 4096 被一个旧 opencode 实例占用（新 bridge 不知道它的随机密码），会自动改用 4097–4116 中的空闲端口，不会再卡 30 秒后启动失败。

## 二、手机端：编译 iOS App（需要 Mac + Xcode 15+）

1. 把 `ocremote/ios` 整个文件夹拷到 Mac；
2. 双击 `OpenCodeRemote.xcodeproj` 打开（若打开失败：新建一个同名为 `OpenCodeRemote` 的 iOS App 项目，把 `OpenCodeRemote/Sources` 里的 Swift 文件拖进去，并把 `OpenCodeRemote/Resources/Info.plist` 设为 Info.plist 即可）；
3. 在 Signing & Capabilities 里选你自己的 Apple ID / Team；
4. iPhone 连接 Mac，选真机后 ⌘R 运行（免费个人证书即可，7 天有效期）。

> App 最低要求 iOS 17。想要 TestFlight 长期分发则需要付费开发者账号。

## 三、连接

1. 手机和电脑连同一 Wi-Fi（或都装 [Tailscale](https://tailscale.com)，用虚拟 IP 连接——出门在外也能用）；
2. 打开 App → 「发现的电脑」里会自动出现你的电脑（mDNS），点它；或选「手动输入地址」；
3. 输入电脑终端上的 6 位配对码 → 配对成功，Token 存入 iOS 钥匙串，以后自动重连。

## 四、App 功能

- **会话**：列表、新建、删除；进入会话发消息，opencode 的回复**逐字流式**显示；工具调用折叠卡片（输入/输出 JSON）；思考过程折叠；执行中可一键中断；可切换模型（搜索）与 Agent（build/plan/general）。
- **文件**：浏览 PC 上 opencode 工作目录的文件树，点开任意文本/源码文件阅读（等宽字体 + 行号，支持滚动）。阅读 opencode 源码就是打开它的安装目录。
- **权限**：opencode 要执行危险操作时，手机上弹出「允许 / 总是允许 / 拒绝」。
- **设置**：查看电脑信息、连接状态、解除配对。

## 五、安全模型

- opencode API 不直接暴露公网，仅 127.0.0.1；
- ocbridge 是唯一入口：`Authorization: Bearer <64位Token>`（或 `?token=`，SSE 用）；
- 配对码 6 位、15 分钟有效、最多错 5 次、一次性换取 Token；
- Token 存手机钥匙串，不落明文。
- 提醒：局域网 HTTP 是明文传输，家庭网可信；跨公网请走 Tailscale（加密隧道）。

## 六、目录结构

```
ocremote/
├── bridge/            # Go 桥接服务器
│   ├── main.go        # 入口、启动横幅
│   ├── server.go      # HTTP 路由、Token 鉴权、配对
│   ├── proxy.go       # 反向代理 + SSE 透传（FlushInterval=-1）
│   ├── opencode.go    # opencode 进程管理、密码抓取、健康检查
│   ├── pair.go        # 配对码
│   ├── mdns.go        # _ocbridge._tcp 广播
│   └── hide_*.go      # Windows 后台启动子进程
└── ios/
    ├── OpenCodeRemote.xcodeproj/
    └── OpenCodeRemote/
        ├── Sources/   # 14 个 Swift 文件（模型/网络/SSE/发现/各视图）
        └── Resources/Info.plist
```

## 常见问题

**Q: 默认模型 403（如 "not available in your region"）？**
那是 openrouter 侧的模型限制。在会话里点 ⚙ →「切换模型」换一个你已配置的 provider 模型（如 amd 的 DeepSeek）。

**Q: 手机上 SSE 断开？**
App 会自动指数退避重连（1s→2s→…→10s）。若长时间断开，检查电脑防火墙是否放行 8790 端口。

**Q: 找不到 opencode？**
`opencode serve` 由 ocbridge 自动启动；若 opencode 装在自定义位置，用 `-opencode <路径>` 指定。

**Q: 想换项目目录？**
`ocbridge -dir C:\path\to\project` 后重新连接，新会话就在该项目里运行。

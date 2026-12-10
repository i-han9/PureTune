# PureTune for macOS（原生 Swift / AppKit & SwiftUI 适配版）

> 零 Electron / Chromium / .NET 跨平台运行时包袱 · 纯 macOS 系统框架原生构建 · DMG 安装包仅 **2.4 MB**

本目录（`PureTuneMac/` 与 `scripts/build-macos-app.sh`）为 **PureTune** 的原生 macOS 适配实现，完整保留原版 Windows (`.NET 10 WPF + BASS`) 的全部产品灵魂、6 套设计师配色与双平台自有账号接入协议，并深度融合 macOS 原生桌面特权。

---

## 核心特性（macOS 原生适配亮点）

1. **纯系统原生零外部依赖架构（2.4 MB 极致体积）**
   - 100% 基于 macOS 系统内置框架（`SwiftUI`、`AppKit`、`AVFoundation`、`CommonCrypto`、`CryptoKit`、`CoreImage`、`MediaPlayer`），**零第三方 Swift Package 或闭源动态库依赖**；
   - 自动低功耗后台瘦身（`LowPowerMonitor`）：监听窗口最小化、`NSWindow.occlusionState` 完全遮挡或其他前台应用全屏（如游戏/全屏视频，无需屏幕录制权限），2 秒内自动冻结环境光动画并释放大图缓存池，切回前台 `0ms` 瞬时恢复。
2. **预热无缝连播与可调柔和淡出音频管线（`GaplessAudioEngine`）**
   - 基于 `AVQueuePlayer` 队列预热管线，临近曲尾 15 秒自动预解析并挂载下一首音频流；
   - 支持 **暂停柔和淡出**（`关闭 / 0.4s / 0.65s / 1.0s` 余弦指数平滑音量曲线）与带 Referer 多镜像临时流回退机制（30 分钟自动回收，引用计数保护当前与预热曲目）；
   - 原生接入 `MPNowPlayingInfoCenter` 与 `MPRemoteCommandCenter`：完整支持 **Mac 键盘媒体键（F7/F8/F9）、控制中心 Now Playing 封面进度卡片及 AirPods 捏合切歌**。
3. **6 套设计师配色、沉浸双语流光歌词页与纯享封面模式**
   - 像素级还原原版 6 套高对比配色：**雅致红白（默认） / 极简纯白 / 暖纸素白 / 石墨深灰 / 纯粹极黑 / 流光沉浸**，并针对浅色主题微调轻瓷质感侧边栏、滚动条轨道与底部胶囊键盘焦点样式；
   - `ColorExtractor` 24×24 HSL 12 色相桶实时封面取色，驱动沉浸歌词页动态流体氛围背景、Apple Music 风格微景深弹性居中歌词、双语 `译` 开关、歌词时间偏移与字号实时微调、流体胶囊进度条悬停预览时间戳、7 档音质保进度就地无缝切换，以及点击封面进入 **纯享封面模式**。
4. **跨全屏空间鼠标穿透悬浮桌面歌词（`NSPanel`）与菜单栏常驻控制（`NSStatusItem`）**
   - 基于 `.nonactivatingPanel` + `.canJoinAllSpaces` + `.fullScreenAuxiliary` 实现跨虚拟桌面与全屏应用上方的无焦点置顶桌面歌词（支持 **歌词页多行滚动** 与 **传统单行** 双模式独立尺寸/字号记忆与柔光文字描边）；
   - 原生 `panel.ignoresMouseEvents = true` 硬件级鼠标穿透；开启穿透后可通过 **macOS 顶部系统菜单栏图标**、沉浸歌词页顶栏或在主窗口聚焦时按 `⌘ + ⇧ + L` 一键解除穿透。
5. **网易云音乐 & QQ 音乐双平台自有账号接入**
   - 纯 Swift 大整数 `BigUInt.modPow` 1024-bit RSA + `CommonCrypto` AES 完整实现网易云 `WEAPI / EAPI` 协议（扫码登录、匿名访客、歌单、日推、私人 FM 漫游、三级回退搜索、四级回退音质直链、双语歌词与听歌打卡）；
   - 完整实现 QQ 音乐 **手机 QQ 扫码 + 微信扫码 + 手动粘贴 Cookie** 三通道登录、`musicu.fcg` 三套信封与真实 `media_mid` 6 档音质（臻品母带 2.0 / 全景声 / Hi-Res / SQ 无损 / HQ / 标准）自动降级回退。

---

## macOS 快捷键

> 以下为应用内快捷键（主窗口聚焦时生效，无需系统辅助功能权限）；媒体键播放控制通过系统 `MPRemoteCommandCenter` 全局响应。

| 快捷键 | 功能 |
| :--- | :--- |
| `Space` | 播放 / 暂停（非输入框焦点时） |
| `←` / `→`（或 `⌘ + ←` / `⌘ + →`） | 上一首 / 下一首 |
| `↑` / `↓` | 调节音量（`±5%`） |
| `⌘ + ,` | 打开偏好设置 |
| `⌘ + L` | 开启 / 关闭桌面悬浮歌词 |
| `⌘ + ⇧ + L` | 开启 / 解除桌面悬浮歌词鼠标穿透 |
| `Esc` | 依次关闭顶层弹窗 / 退出纯享封面 / 收起沉浸歌词页 / 收起队列抽屉 |

---

## 编译、测试与打包 `.app` / `.dmg`

### 环境要求
- macOS 14.0 (Sonoma) 及以上（Apple Silicon `arm64` / Intel）
- Xcode 15.4+ 或 Swift 5.10 / 6.x Command Line Tools

### 运行自动化单元测试（44 项全链路单测）
```bash
cd PureTuneMac
swift test
```

### 一键打包签名版 `PureTune.app` 与 `.dmg` 镜像
```bash
./scripts/build-macos-app.sh --release --dmg
```
构建产物输出于 `dist/` 目录：
- `dist/PureTune.app`（已包含 Retina 多尺寸 `AppIcon.icns`、资源 Bundle 与本地 Ad-hoc 代码签名，可直接双击运行或拖入 `/Applications`）
- `dist/PureTune-macOS-<arch>.dmg`（约 2.4 MB 标准压缩磁盘镜像，例如 Apple Silicon 为 `PureTune-macOS-arm64.dmg`）

---

## 数据存储与合规说明

- 本地设置与会话文件保存在 `~/Library/Application Support/PureTune/`，封面缩略图与临时流缓存保存在 `~/Library/Caches/PureTune/`（不含任何遥测或外部中转服务）。
- 本适配版本严格遵循原仓库 [README.md](README.md) 中的非商业开源学习性质与版权合规声明，不内置任何音乐资源，亦不提供任何 VIP 权限破解或加密音频逆向功能。

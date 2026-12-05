# 领驭 900（LynkPulse · iOS 源码工程）

面向领克 900（Flyme Auto 2.5）及未来自研车机生态的 **100% 原生 Swift + SwiftUI 独立客户端**。采用深邃极光科技视觉体系，最低支持 **iOS 16.0**，使用 Xcode 27.2 / iOS 27.2 SDK 构建，原生适配标准 iPhone 与 iPhone Duo 折叠屏分栏。当前版本为 **`v1.2.0`（Build 26）**。

> **许可协议**：详见仓库根目录 [LICENSE](../LICENSE) —— **仅限个人学习、研究与自用，严禁任何形式商用**。

## 模块结构

| 模块 | 核心文件 | 能力说明 |
| --- | --- | --- |
| 协议与数据分析核心 | `Core/Sources/LightboxProtocol/` | 纯 Foundation 协议栈：ADB 帧与 Sync 传输、RSA 公钥编码、二维码与深链路由、OTA/记录仪 Range 断点续传/应用市场模型、领克 900 `schemaVersion = 7` 车况两层白名单解析、每日里程增量、自定义字体校验、阈值告警与本地历史归档（**43 项单元测试**） |
| 极光视觉设计体系 | `AuroraDesignSystem.swift` | 统一深邃极光渐变、玻璃态微描边卡片、领克 900 光带装饰条、发光图标徽章与状态胶囊组件，支持全局主题切换 |
| 首页与旗舰车况看板 | `DashboardView.swift`<br>`VehicleInfoView.swift`<br>`VehicleControlClient.swift` | 极光座舱主卡、双色油电续航看板、领克 900 矢量四轮胎压俯视图（阈值变色）、交互式 Swift Charts 长期趋势图（12V 健康 / 电芯压差 / 每日里程 / 累计里程）、一键生成车况分享海报与自定义提醒阈值 |
| 远程查看与语音喊话 | `RemoteHubView.swift`<br>`RemoteViewClient.swift`<br>`RemoteViewScreen.swift` | WebRTC 多镜头实时查看（车内 2 防镜像）、清晰度持久化、4x 双指缩放/拖动/双击复位、横竖屏全屏沉浸模式、帧级高清抓拍存相册、远程喊话与内嵌折叠行人停留预警 |
| 远程灯语与创作工作室 | `LightShowView.swift`<br>`LightStudioEngine.swift`<br>`LightStudioView.swift` | 视觉灯语网格、悬浮快捷控灯坞、内置灯效与凝视开关；前 `364×28` / 后 `246×8` 实车 LED 点阵预览、自定义 `.ttf`/`.otf` 字体（≤10MB）、字号/速度滑块、GIF 动图导入、视频裁剪与 30 个收藏夹 |
| 车机安装、市场与运维 | `ConnectionView.swift`<br>`ADBClient.swift`<br>`DeviceDiscovery.swift`<br>`OfficialOTAClient.swift`<br>`CarMarketView.swift`<br>`CarAppsView.swift` | 三步极光无线安装引导、自定义 APK 与官方包 SHA-256 校验、应用市场在线下载、Android 11–15 随机热点网关探测、Keychain RSA-2048 ADB 认证、`user 12 / 13 / 100` 多屏安装与权限体检 |
| 记录仪与系统集成 | `DashcamClient.swift`<br>`DashcamView.swift`<br>`VehicleAppIntents.swift`<br>`QRScannerView.swift` | 行车记录仪禁用蜂窝热点直连、HTTP `Range` 断点续传、按日期分组双列画廊与多选批量存相册；iOS 16+ 原生 Siri & 快捷指令（`AppIntents`）；`lightbox://` 深链与三合一扫码 |

## 本地构建与测试（macOS）

```sh
swift test --package-path ios-app/Core
xcodebuild -project ios-app/LightboxTrial.xcodeproj -scheme LightboxTrial \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

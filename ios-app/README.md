# 领驭 900（LynkPulse · iOS 源码工程）

面向领克 900（Flyme Auto 2.5）及未来自研车机生态的 **100% 原生 Swift + SwiftUI 独立客户端**。采用深邃极光科技视觉体系，最低支持 **iOS 16.0**，使用 Xcode 27.2 / iOS 27.2 SDK 构建，原生适配标准 iPhone 与 iPhone Duo 折叠屏分栏。当前版本为 **`v1.1.0`（Build 25）**。

> **许可协议**：详见仓库根目录 [LICENSE](../LICENSE) —— **仅限个人学习、研究与自用，严禁任何形式商用**。

## 模块结构

| 模块 | 核心文件 | 能力说明 |
| --- | --- | --- |
| 协议与数据分析核心 | `Core/Sources/LightboxProtocol/` | 纯 Foundation 协议栈：ADB 帧与 Sync 传输、RSA 公钥编码、二维码与深链路由、OTA/记录仪/应用市场模型、领克 900 `schemaVersion = 7` 车况两层白名单解析、油电占比分析、自定义阈值告警、90 天本地历史归档与灯语收藏存储（**40 项单元测试**） |
| 极光视觉设计体系 | `AuroraDesignSystem.swift` | 统一深邃极光渐变、玻璃态微描边卡片、领克 900 光带装饰条、发光图标徽章与状态胶囊组件 |
| 首页与旗舰车况看板 | `DashboardView.swift`<br>`VehicleInfoView.swift`<br>`VehicleControlClient.swift` | 极光座舱主卡、双色油电续航看板、领克 900 矢量四轮胎压俯视图（阈值变色）、Swift Charts 长期趋势图（12V 健康 / 电芯压差 / 累计里程）、自定义提醒阈值、离线缓存与下拉刷新 |
| 远程查看与语音喊话 | `RemoteHubView.swift`<br>`RemoteViewClient.swift`<br>`RemoteViewScreen.swift` | WebRTC 多镜头实时查看（车内 2 防镜像）、清晰度持久化、4x 双指缩放/拖动/双击复位、横竖屏全屏沉浸模式、帧级高清抓拍存相册（`CVPixelBuffer` + `I420` 零黑屏）与远程喊话 |
| 远程灯语与创作工作室 | `LightShowView.swift`<br>`LightStudioEngine.swift`<br>`LightStudioView.swift` | 灯语库与内置灯效、凝视开关、壁纸状态、寻车播报；前 `364×28` / 后 `246×8` 像素画布、9 套场景模板、30 个本地收藏夹、GIF 动图逐帧导入、视频裁剪、30fps H.264 MP4 打包与热点直传 |
| 车机安装、市场与运维 | `ADBClient.swift`<br>`DeviceDiscovery.swift`<br>`OfficialOTAClient.swift`<br>`CarMarketView.swift`<br>`CarAppsView.swift` | 自定义 APK 与官方包流式下载/SHA-256 校验、应用市场在线下载与一键推送、Android 11–15 随机热点网关探测、Keychain RSA-2048 ADB 认证、`user 12 / 13 / 100` 多屏安装与权限体检 |
| 记录仪与系统集成 | `DashcamClient.swift`<br>`DashcamView.swift`<br>`VehicleAppIntents.swift`<br>`QRScannerView.swift` | 行车记录仪禁用蜂窝热点直连与字节校验存相册；iOS 16+ 原生 Siri & 快捷指令（`AppIntents`）；`lightbox://` 深链与三合一扫码 |

## 本地构建与测试（macOS）

```sh
swift test --package-path ios-app/Core
xcodebuild -project ios-app/LightboxTrial.xcodeproj -scheme LightboxTrial \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

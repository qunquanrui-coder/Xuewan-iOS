# 车机连接（Xuewan-iOS 源码工程）

面向领克 900（Flyme Auto 2.5）车主的 **100% 原生 Swift + SwiftUI 独立重写 iOS 客户端**。最低支持 **iOS 16.0**，使用 Xcode 27.2 / iOS 27.2 SDK 构建，原生适配标准 iPhone 与 iPhone Duo 折叠屏分栏布局。当前版本为 **`v1.0.0` 正式版（Build 24）**。

## 模块总览

| 模块 | 核心文件 | 能力说明 |
| --- | --- | --- |
| 协议与数据分析核心 | `Core/Sources/LightboxProtocol/` | 纯 Foundation 协议栈：ADB 帧与 Sync 传输、RSA 公钥编码、二维码与深链路由、OTA/记录仪/应用市场模型、领克 900 `schemaVersion = 7` 车况解析与两层白名单、油电占比分析、自定义阈值告警、90 天本地历史归档与灯语收藏存储（配备 **40 项单元测试**） |
| 首页与旗舰车况看板 | `DashboardView.swift`<br>`VehicleInfoView.swift`<br>`VehicleControlClient.swift` | 双色油电续航卡片、领克 900 矢量四轮胎压俯视图（阈值变色）、Swift Charts 长期趋势图（12V 健康 / 电芯压差 / 累计里程）、自定义车况提醒阈值、车主/工程两层视图、离线缓存与下拉刷新 |
| 远程查看与语音喊话 | `RemoteViewClient.swift`<br>`RemoteViewScreen.swift` | WebRTC 多镜头实时查看（车内 2 防镜像）、清晰度持久化、4x 双指缩放/拖动/双击复位、横竖屏全屏沉浸模式、帧级高清抓拍存相册（硬件 `CVPixelBuffer` + 软解 `I420` 零黑屏）、远程喊话与音频路由安全释放 |
| 远程灯语与创作工作室 | `LightShowView.swift`<br>`LightStudioEngine.swift`<br>`LightStudioView.swift` | 灯语库与车机内置灯效、凝视开关、壁纸状态、寻车播报；前 `364×28` / 后 `246×8`（左右相同/镜像/贯通 + 车标指示）像素画布、9 套场景模板、30 个本地收藏夹、GIF 动图逐帧导入、视频起止裁剪、30fps H.264 MP4 打包与热点直传 |
| 车机安装、市场与运维 | `ADBClient.swift`<br>`DeviceDiscovery.swift`<br>`OfficialOTAClient.swift`<br>`CarMarketView.swift`<br>`CarAppsView.swift` | 官方车机包流式下载与 SHA-256 校验、应用市场在线下载与一键安装、Android 11–15 随机热点网关探测、Keychain RSA-2048 ADB 认证、`user 12 / 13 / 100` 多屏安装、悬浮窗/HUD 权限体检与多空间残留清理 |
| 记录仪、社区与系统集成 | `DashcamClient.swift`<br>`DashcamView.swift`<br>`CommunityServicesView.swift`<br>`VehicleAppIntents.swift`<br>`QRScannerView.swift` | 行车记录仪禁用蜂窝热点直连、字节校验存相册；官方公告/社区动态/行人停留预警/带图反馈；iOS 16+ 原生 Siri & 快捷指令（`AppIntents`）；`lightbox://` 深链与相机/相册/手电筒三合一扫码 |

## 本地构建与测试（macOS）

```sh
# 运行 40 项核心单元测试
swift test --package-path ios-app/Core

# 构建 iOS 模拟器版本
xcodebuild -project ios-app/LightboxTrial.xcodeproj -scheme LightboxTrial \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

## 全能签 / SideStore 订阅源

- **国内镜像源（jsDelivr CDN，推荐）**：`https://cdn.jsdelivr.net/gh/qunquanrui-coder/Xuewan-iOS@main/repo/apps.json`
- **GitHub 实时源**：`https://raw.githubusercontent.com/qunquanrui-coder/Xuewan-iOS/main/repo/apps.json`

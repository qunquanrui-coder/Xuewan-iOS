# 车机连接（Xuewan-iOS）

> **面向领克 900（Flyme Auto 2.5）车主的 100% 原生 Swift + SwiftUI iOS 独立重写客户端**  
> **当前版本：`v1.0.0` 正式版（Build 24）** · 支持 **iOS 16.0+** · 原生适配标准 iPhone 与 **iPhone Duo 折叠屏分栏**

本项目并非旧版 Android APK 的简单搬运或套壳移植，而是以 **Swift / SwiftUI / Swift Charts / AppIntents / WebRTC / Network.framework** 从零完全独立重写打造的原生 iOS 车机互联客户端。在完整兼容车机端 `LIGHTBOX MAX` 公开授权协议的基础上，围绕苹果生态与领克 900 实车体验重构了全部交互视觉、数据处理与本地能力。

---

## 核心功能亮点

### 1. 旗舰级实时车辆信息与健康趋势看板
- **双色油电续航看板**：首页与车辆信息页采用新能源旗舰视觉卡片，以青色（纯电）+ 橙色（燃油）双段能量条直观呈现综合续航、表显电量与剩余油量（同步显示 `%` 与 `L`）。
- **领克 900 矢量四轮胎压俯视图**：内置前后交互灯带车身轮廓，实时呈现四轮胎压、胎温与状态，并按正常（青绿）/ 偏离阈值（琥珀黄）/ 车机告警（红）动态变色。
- **车主友好两层视图**：针对领克 900 `schemaVersion = 7` 实车数据深度定制白名单，自动屏蔽 250+ 条 CAN 原始调试帧与无效哨兵值；主界面仅保留日常高价值指标（续航、油量、纯电/燃油累计里程、平均油耗、可用电量、机油液位、12V 蓄电池、座舱温度、空悬高度等），将高压电芯压差、绝缘阻值、热管理水泵等约 50 项维修工程参数全中文整理并折叠于页面底部。
- **油电出行分析 & Swift Charts 长期趋势**：直观统计纯电 vs 燃油累计行驶占比；纯本机按天自动归档车况快照（最长保留 90 天，不上传云端），以原生折线/柱状图追踪 **12V 小电瓶健康度**、**高压电芯压差（mV）** 与 **累计里程** 变化。
- **自定义车况提醒阈值**：支持自由设定低/高胎压（bar）、12V 低电压、低纯电续航与低油量阈值，触发后自动置顶高亮提醒；支持离线缓存查看与 15 秒自动刷新。

### 2. 远程实时看车与语音喊话（WebRTC）
- **多镜头高清实时查看**：接入官方 `/rtc-v2` 安全信令与 WebRTC 视频通路，支持流畅 / 高清 / 超清画质记忆、多视角切换与车内 2 视角自动防镜像。
- **全屏沉浸 & 4x 手势缩放**：支持横竖屏全屏沉浸查看、双指最高 4 倍缩放、拖动查看细节、双击快速复位。
- **帧级高清抓拍存相册**：按需从 WebRTC 视频帧硬件（`CVPixelBuffer`）/ 软解（`I420`）缓冲直接提取原画，彻底杜绝 Metal 视图黑屏截图，自动还原旋转与镜像并一键写入系统相册。
- **远程语音喊话**：支持一键车外/车内喊话与静音切换，结束喊话或切到后台时自动释放 `AVAudioSession` 归还音乐/蓝牙音频路由。

### 3. 远程灯语控制 & 灯语创作工作室（LightStudio）
- **远程灯语与车控**：浏览/播放/暂停/恢复/停止车机灯语库与内置灯效、开关凝视场景、查询壁纸状态及寻车播报。
- **领克 900 原生像素画布**：实时预览前灯 `364×28` 与后灯 `246×8`（支持左右相同 / 左右镜像 / 整条贯通及物理车标分区指示）。
- **全格式素材创作**：支持文字动效、静态图片、**GIF 动图逐帧解码**以及**相册视频起止裁剪转码**，一键导出静态 PNG 或 30fps H.264 MP4 整套作品包（`edited-light.zip`），支持热点扫码直传车机或本地 ZIP 分享。
- **我的灯语收藏夹 & 场景模板**：内置 9 套常用车主场景模板，支持本地收藏最多 30 套自定义方案随时一键切换。

### 4. 车机安装、应用市场与多屏空间管理
- **官方包 OTA 与离线缓存**：直连公开 OTA 目录拉取中控 `LIGHTBOX MAX`、后排吸顶屏与壁纸组件，完整校验 SHA-256。
- **车机应用市场**：在线浏览车机音乐、影视、浏览器与工具，支持带进度下载（可随时取消）并一键推送安装。
- **原生 Swift ADB 引擎**：内置完整 ADB TCP + Keychain RSA-2048 认证与 Android 11–15 随机热点网关探测，支持领克 900 多屏空间（`user 12 / 13 / 100`）流式安装、悬浮窗与 HUD 无障碍权限体检、清除数据及第三方应用管理。

### 5. 行车记录仪热点直连 & 社区服务
- **行车记录仪**：扫描车机记录仪二维码直连（自动禁用蜂窝回退）、按分类与视角筛选、在线预览、字节完整性校验与一键保存到系统相册，并支持云端远程查询/启停。
- **公告、行人停留预警与反馈**：内置官方公告与社区动态、行人停留预警策略配置与事件确认，以及最多 3 张配图的意见反馈。

### 6. 原生 iOS 生态深度集成
- **Siri 与快捷指令（App Intents）**：免装独立 Extension（完全兼容全能签），支持直接说 **「用 车机连接 查续航 / 查车况」** 免开 App 播报电量、续航、油量与异常提醒，或一键直达车辆信息、远程看车、灯语创作。
- **全局交互打磨**：支持 `lightbox://` URL Scheme 深链唤起、相机/相册/手电筒三合一全能扫码、全应用下拉刷新、触觉反馈与 iPhone Duo 展开分栏无缝切换。

---

## 安装与订阅更新

### 方式一：添加软件源（全能签 / 轻松签 / SideStore / AltStore 推荐）

添加后每次发布新版本**无需卸载旧版**，直接在签名工具里点击更新并覆盖签名安装即可，自动保留车辆绑定、历史趋势、收藏夹与 Keychain 密钥：

- **国内直连镜像源（jsDelivr CDN，推荐）**：
  ```text
  https://cdn.jsdelivr.net/gh/qunquanrui-coder/Xuewan-iOS@main/repo/apps.json
  ```
- **GitHub 实时源**：
  ```text
  https://raw.githubusercontent.com/qunquanrui-coder/Xuewan-iOS/main/repo/apps.json
  ```

> **覆盖更新提醒**：签名时请保持原 Bundle ID（`com.qunquanrui.xuewantrial`）不变，并使用同一张签名证书直接覆盖安装。

### 方式二：直接下载 IPA & 免费自动续签

1. 前往 **[GitHub Releases](https://github.com/qunquanrui-coder/Xuewan-iOS/releases)** 下载最新版未签名 `LightboxTrial-unsigned.ipa`（附 `.sha256` 校验文件）。
2. 无付费签名证书的用户可查看 **[iOS 免费自签名安装与 7 天自动续签指南](docs/ios-sideload-guide.md)**（基于 SideStore + LocalDevVPN/StosVPN + 快捷指令自动化，0 费用自动续签）。

---

## 技术架构与工程目录

项目采用 **协议核心与 UI 完全解耦** 的双层 Swift 架构：

- **`ios-app/Core`（SwiftPM `LightboxProtocol`）**：纯 Foundation 零 UI 依赖的协议编解码、ADB 同步协议、二维码路由、车况解析、数据分析、阈值计算与本地历史归档模块，配备 **40 项单元测试**。
- **`ios-app/LightboxTrial`（SwiftUI App）**：原生 iOS 16+ 界面层、WebRTC 视频与抓拍引擎、LightStudio 渲染编码管线、Swift Charts 图表与 AppIntents Siri 入口。
- **自动化 CI 构建与校验**：每次提交自动在 GitHub Actions（Xcode 27.2 / iOS 27.2 SDK）执行 40 项单元测试、模拟器构建与真机未签名 `arm64` IPA 打包。

| 目录 | 说明 |
| --- | --- |
| [ios-app](ios-app/README.md) | 原生 SwiftUI iOS 工程源码、`LightboxProtocol` 核心包与单元测试 |
| [repo/apps.json](repo/apps.json) | 全能签 / SideStore / AltStore 软件源清单 |
| [scripts](scripts/update_repo_json.py) | 软件源清单自动更新与校验脚本 |
| [docs](docs/ios-sideload-guide.md) | 免费自签名教程、通信协议记录与平台差异说明 |
| [protocol-verifier](protocol-verifier/README.md) | 独立的本机 ADB 首包验证工具 |

### 本地构建与运行测试（macOS）

```sh
# 1. 运行 40 项 Swift 协议与数据分析单元测试
swift test --package-path ios-app/Core

# 2. 编译 iOS 模拟器目标
xcodebuild -project ios-app/LightboxTrial.xcodeproj -scheme LightboxTrial \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

---

## 平台边界与合规说明

1. **合规与授权边界**：本客户端仅作为手机端互联工具接入车机及公开服务端的合法授权接口；所有远程控制、灯语播放、动态创作权限、远程查看配额与行车安全策略（P 挡/车速校验）均由官方服务端与车机端独立校验，本项目不绕过、不修改任何商业授权或安全机制。
2. **iOS 平台特性差异**：
   - **ADB 通道**：支持经典 ADB TCP（默认 `5555` 端口）及 RSA-2048 密钥认证，暂不支持 Android 无线调试 `STLS` TLS 通道。
   - **锁屏后台推送（APNs）**：自签名证书不含苹果正式推送权限，行人停留预警支持 App 内实时查看、策略配置与事件确认。
   - **系统通知同步 HUD**：受限于 iOS 沙盒机制，第三方 App 无法读取其他 App 的系统通知。

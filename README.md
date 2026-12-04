# 学玩 LIGHTBOX 手机端 iOS 移植

移植对象是 LIGHTBOX 手机端 3.6.7 / build 43，目标车型为领克 900（Flyme Auto 2.5）。当前已发布原生 SwiftUI iOS 客户端（支持普通 iPhone iOS 16.0+ 与 iPhone Duo 自适应分栏），覆盖：

- **车机安装、应用市场与多屏管理**：官方车机包 OTA 下载与 SHA-256 校验、内置学玩车机应用市场（音乐/影视/浏览器/工具多包名渠道）、热点/局域网自动发现、完整经典 ADB TCP（如 5555）RSA-2048 认证（暂不支持 Android 无线调试 `STLS` TLS 通道）、领克 900 多屏空间（`user 12 / 13 / 100`）流式安装、悬浮窗与 HUD 无障碍权限体检、第三方应用管理与多空间残留彻底清理；
- **行车记录仪热点直连与远程开关**：扫描车机记录仪二维码直连（自动禁用蜂窝回退）、录像列表筛选、在线流式预览与一键保存到 iOS 系统相册，并支持云端远程查询/启停记录仪服务；
- **车辆安全绑定与实时车辆信息看板**：扫描车机绑定二维码持久化授权会话、车机 `LIGHTBOX MAX` 版本检查与更新提醒、通过 `/rtc-v2` `vehicle_info.status` 自动拉取并卡片化展示电量/油量、续航里程、总里程、四轮胎压胎温、车内外温度、空气悬架与行程能耗等全部 11 类实时车况；
- **远程灯语、壁纸状态、远程查看与喊话（WebRTC）**：通过官方 `/rtc-v2` 安全信令浏览/播放/暂停/恢复/停止已授权灯语库、凝视/场景控制、车机壁纸状态查询、寻车播报，以及实时 WebRTC 远程视角、多镜头切换与麦克风远程喊话（`reoffer` + `mobile_mic`）；
- **灯语创作工作室（LightStudio）**：内置领克 900 前灯（`364×28`）与后灯（`246×8`，左右各 `123×8`）实时像素画布，支持文字、相册图片、**相册视频裁剪转码**与静态 PNG / 动态 H.264 MP4（`1040×256` / `984×256`）整套打包（`edited-light.zip`），热点扫码直传车机「接收手机剪辑」；
- **社区动态、官方公告、行人停留预警与意见反馈**：支持浏览官方公告与社区车友动态、在 App 内管理已绑定车辆的行人停留预警策略/暂停/事件确认，以及带图（最多 3 张）提交官方意见反馈。

> **iOS 与 Android 平台差异说明**：
> 1. **ADB 连接通道**：当前 iOS 版以经典 ADB TCP（`5555` 端口）为支持路径；Android 无线调试 TLS（`STLS`）配对通道暂不支持直接握手，扫码识别到热点/配对二维码时诊断日志仅记录脱敏类型，不落盘明文密码或配对码。
> 2. **后台锁屏提醒（APNs）**：Android 原版可在后台接收车辆事件并通过系统通知直达行人停留详情；iOS 自签名版本（免费 SideStore 证书不含 `aps-environment` 权限）目前支持 App 内查看、配置与确认，若需补齐锁屏后台推送，需后续配合官方服务端接入 Apple APNs 与正式推送签名。
> 3. **手机通知同步 HUD**：iOS 系统沙盒禁止第三方 App 读取其他 App 的通知，无法移植 Android 的 `NotificationListenerService`。

[手机端功能范围](docs/mobile-scope.md)

## 软件源订阅（支持全能签 / 轻松签 / SideStore / AltStore 一键覆盖更新）

添加以下软件源后，每次发布新版本**无需卸载旧版**，直接在签名工具里点更新并覆盖签名安装即可（自动保留车机绑定与 Keychain 密钥）：

- **GitHub 官方源地址**：
  `https://raw.githubusercontent.com/qunquanrui-coder/Xuewan-iOS/main/repo/apps.json`
- **国内直连镜像源（jsDelivr CDN，全能签推荐）**：
  `https://cdn.jsdelivr.net/gh/qunquanrui-coder/Xuewan-iOS@main/repo/apps.json`

> **覆盖更新注意事项**：在全能签（ESign）中**软件源 → 右上角 `+` → 添加源**粘贴上方地址；签名时请**保持原 Bundle ID（`com.qunquanrui.xuewantrial`）不变**，并使用**同一张签名证书**，即可直接覆盖安装，不用先删旧 App。

## 快速下载与免费自签名安装（无需购买全能签）

1. 前往 **[GitHub Releases](https://github.com/qunquanrui-coder/Xuewan-iOS/releases)** 下载最新版 `LightboxTrial-unsigned.ipa`。
2. 完整免费自签名与 7 天全自动续签教程（**SideStore + LocalDevVPN/StosVPN + iOS 快捷指令自动化**，0 费用、首次装好后脱离电脑自动续签）：查看 **[iOS 免费自签名安装与自动续签指南](docs/ios-sideload-guide.md)**。

| 目录 | 内容 |
| --- | --- |
| [android-original](android-original/README.md) | 用户提供的原始 APK 及其来源记录 |
| [car-original](car-original/README.md) | 中控车机 APK 发布信息，供特定版本安装测试参考 |
| [reverse-analysis](reverse-analysis/sample-3.6.7.json) | Python 检查脚本、依赖清单和可重复生成的样本记录 |
| [docs](docs/protocol-analysis.md) | 协议证据、[Reverse-Skill 工具链审查](docs/reverse-skill.md)及 [iOS 可行性记录](docs/feasibility.md) |
| [protocol-verifier](protocol-verifier/README.md) | 独立的本机 ADB 首包验证程序和测试 |
| [ios-app](ios-app/README.md) | SwiftUI 试用版、Xcode 工程和 iOS 构建说明 |
| [tests](tests/emulator-3.6.7.md) | Android 模拟器对照实验、页面截图及 [APK 静态检查](tests/phase-1.md) |
| build | 后续构建产物目录 |

## 重做 APK 静态检查

从项目根目录在 PowerShell 中运行。脚本需要 Python 3.11 或以上版本。

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r .\reverse-analysis\requirements.txt
.\.venv\Scripts\python.exe .\reverse-analysis\inspect_apk.py .\android-original\lightbox-mobile-3.6.7-build43-protected.apk --expected-sha256 74dad428d7374c98ab4df7495eb6e64c8709a97d34d4861efcf7539fcb455456
```

用 Android SDK Build Tools 的 `apksigner` 进行签名验证。

```powershell
apksigner verify --verbose --print-certs .\android-original\lightbox-mobile-3.6.7-build43-protected.apk
```

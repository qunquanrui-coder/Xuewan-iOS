# 学玩 LIGHTBOX 手机端 iOS 移植

移植对象是 LIGHTBOX 手机端 3.6.7 / build 43，目标车型为领克 900（Flyme Auto 2.5）。当前已发布原生 SwiftUI iOS 客户端（支持普通 iPhone iOS 16.0+ 与 iPhone Duo），支持官方车机包 OTA 下载与校验、热点/局域网自动发现、完整 ADB RSA-2048 认证、领克 900 多屏空间（`user 12 / 13 / 100`）流式安装、悬浮窗权限补齐、多空间残留清理与相机实时扫码。[手机端功能范围](docs/mobile-scope.md)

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

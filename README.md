# 学玩车机安装助手 iOS 移植

研究对象是领克 900 的 LIGHTBOX 手机端安装流程。已完成 APK 静态检查和 Android 模拟器对照实验，确认 3.6.7 手机端在测试环境中以 ADB 发现和识别设备。目标固件的授权、上传和安装流程还有待确认。

| 目录 | 内容 |
| --- | --- |
| [android-original](android-original/README.md) | 用户提供的原始 APK 及其来源记录 |
| [car-original](car-original/README.md) | 中控车机 APK 的发布信息和获取进度 |
| [reverse-analysis](reverse-analysis/sample-3.6.7.json) | Python 检查脚本、依赖清单和可重复生成的样本记录 |
| [docs](docs/protocol-analysis.md) | 协议证据、[Reverse-Skill 工具链审查](docs/reverse-skill.md)及 [iOS 可行性记录](docs/feasibility.md) |
| [protocol-verifier](protocol-verifier/README.md) | 独立的本机 ADB 首包验证程序和测试 |
| [ios-app](ios-app/README.md) | iOS 开发状态 |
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

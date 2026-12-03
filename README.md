# 学玩车机安装助手 iOS 移植

研究对象是领克 900 的 LIGHTBOX 手机端安装流程。当前完成了 Android 样本校验、外层代码静态分析和 iOS 依赖初筛。目标固件的授权安装接口还有待确认。

| 目录 | 内容 |
| --- | --- |
| [android-original](android-original/README.md) | 用户提供的原始 APK 及其来源记录 |
| [reverse-analysis](reverse-analysis/sample-3.6.7.json) | Python 检查脚本、依赖清单和可重复生成的样本记录 |
| [docs](docs/protocol-analysis.md) | 协议证据及 [iOS 可行性记录](docs/feasibility.md) |
| [ios-app](ios-app/README.md) | iOS 开发状态 |
| [tests](tests/phase-1.md) | Windows 上已执行的验证及工具版本 |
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

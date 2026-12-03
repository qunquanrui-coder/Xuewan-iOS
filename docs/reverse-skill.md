# Reverse-Skill 审查与 Windows 工具链

上游地址为 `zhaoxuya520/reverse-skill`，本次克隆并审查了提交 `b972ad0e90f26d8f044828f004da22a4a585da12`。上游为 MIT 许可证。仓库的 Codex 插件负责调用完整路由器，包含渗透和绕过模块。项目采用 Codex 支持的 `.agents/skills/` 目录，注册[只读 APK 分析 skill](../.agents/skills/xuewan-apk-evidence/SKILL.md)，在从本项目目录启动的 Codex 会话中使用。[上游固定版本](https://github.com/zhaoxuya520/reverse-skill/tree/b972ad0e90f26d8f044828f004da22a4a585da12) · [OpenAI 项目级 Skills 目录](https://developers.openai.com/api/reference/cli)

| 审查对象 | 处理结果 |
| --- | --- |
| `skills/apk-reverse/scripts/manifest-summary.ps1` | 原样引入并保留许可证。只读取已解码的 XML，列出包名、权限、组件和启动 Activity。已用本项目样本实跑。 |
| `skills/apk-reverse/scripts/decode.ps1` | 采用其 JADX 和 Apktool 交叉复核思路。上游脚本会根据环境启动引导安装，也会递归清理已存在的解码目录。本项目使用显式工具路径和独立输出目录。 |
| 上游路由器和引导安装 | 已检查入口及其依赖边界，原始克隆保留供审查。项目只注册上述受限的 APK 证据流程。 |

## Windows 工具链

从项目根目录用 PowerShell 7 运行。工具安装到项目的 `.toolchain`。脚本使用固定版本和 SHA-256，安装后检查实际版本。

```powershell
.\reverse-analysis\toolchain.ps1 -InstallMissing
.\reverse-analysis\toolchain.ps1
```

需要复用已下载的官方文件时，可向脚本传入 `-CacheDirectory`。所用依赖为 JADX **1.5.7** 及其自带的 Java、Apktool **3.0.3** 和 Android Platform Tools **37.0.3**。已验证安装和重复检查。车机样本分析还需发布方提供的原始包。[JADX 官方发布](https://github.com/skylot/jadx/releases/tag/v1.5.7) · [Apktool 官方发布](https://github.com/iBotPeaches/Apktool/releases/tag/v3.0.3) · [Android Platform Tools](https://developer.android.com/tools/releases/platform-tools)

## 已执行的 APK 分析

1. 重新核验用户提供的 3.6.7 / build 43 手机 APK 的 SHA-256，和学玩官方记录一致。
2. 使用 Apktool 的仅 Manifest 模式解码，以 JADX 结果交叉验证。Apktool 报告若干主题、图标等应用资源引用未解析，Manifest 组件摘要在两款工具中一致。
3. 使用上游 `manifest-summary.ps1` 生成摘要，确认 12 项权限、4 个 Activity、3 个 Service、2 个 Receiver 和 2 个 Provider。安装前台服务 `CarInstallerService` 声明为 `dataSync` 且未导出，和模拟器中按下安装按钮时的 ActivityManager 记录吻合。[组件摘要](../tests/evidence/lightbox-manifest-summary.txt) · [首次动态测试](../tests/emulator-3.6.7.md)

# LIGHTBOX MAX 中控车机 APK

学玩发布说明列出的中控包为 **LIGHTBOX MAX 3.7.0 / build 118**，文件大小为 **128,338,765 字节**，SHA-256 为 `f5bb1ab836b28bfe83ac6d355ef92c3089f8510e184acb9d20f64c6af1b44db9`。这些值来自发布方，尚未取得文件进行独立核验。[中控版发布说明](https://app.xuewan.uk/docs/lightbox-help.html?v=78#max-release-370)

## 2026-12-03 获取记录

| 来源 | 结果 |
| --- | --- |
| 发布指南中的 3.7.0 更新说明 | 公布中控包的版本、build、大小和 SHA-256，更新说明内没有 APK 下载链接 |
| 市场静态索引及应用详情 JSON | 产品页名为 LIGHTBOX MAX，列出的下载条目为手机端 3.6.7，包名 `uk.xuewan.lightbox.mobile` |
| 旧系统浏览器教程与助手详情 | 网页和公开详情接口均返回 HTTP 200。5 个当前下载项均为安装助手 3.5.0 / build 6，每份 62,057 字节。15 个历史下载条目也未单列 MAX。教程在浏览器下载并打开助手后，才列出安装或更新 MAX 的操作。 [助手页面](https://app.xuewan.uk/app/24) · [旧版教程](https://app.xuewan.uk/docs/lightbox-help.html?v=78#car-installer) |
| 旧助手离线模拟安装 | 3.5.0 / build 6 在普通 Android 15 虚拟机安装并启动。旧助手进入本机 ADB 连接阶段，随后超时，界面未提供 MAX 直链。 [旧助手测试记录](../tests/legacy-helper-emulator.md) |
| 手机 APK ZIP 和可读字符串 | 无独立 APK 条目，顶层 DEX 与明文资源中未发现指向该中控发布包的 URL |
| Android 模拟器联网补测 | 学玩 HTTPS 通道可用。正式中控安装入口仍在设备识别阶段停止，未取得中控包下载链接。[联网测试记录](../tests/emulator-publisher-network.md) |

发布方描述的是手机端找到受支持的目标屏幕后取得安装包。普通 Android 模拟器止于屏幕识别，尚未观察到其中控包下载请求。取得发布方提供的中控 APK 或授权下载链接后，在本目录保存并核对其大小、SHA-256、Manifest 与签名。[学玩安装指南](https://app.xuewan.uk/help#mobile-client) · [市场应用详情](https://app.xuewan.uk/app/19)

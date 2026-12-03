# 车机连接 iOS 试用版

这是以 LIGHTBOX 手机端移植为目标的独立 SwiftUI 应用。普通 iPhone 的最低系统版本为 iOS 16.0，使用 iOS 27.2 SDK 构建以适配 iPhone Duo 的内外屏动态布局。当前版本为 **0.3.0**。[Apple 的 iPhone Duo 适配说明](https://developer.apple.com/iphone-duo/prepare/)

| 能力 | 当前实现 |
| --- | --- |
| 官方车机包 OTA 下载与缓存 | 对接官方公开 OTA 接口（`api.xuewan.uk`），支持查询与流式下载 **LIGHTBOX MAX（中控）**、**后排吸顶屏**、**壁纸组件**，自动核对字节数与 SHA-256 并缓存在本机，支持有网预下载、上车离线推送 |
| 自动发现车机 | 支持 Bonjour（`_adb._tcp` / `_adb-tls-connect._tcp`）、车机热点常用网关快速探测与当前 `/24` 局域网 5555 端口扫描，也可手动填写 IPv4 与端口 |
| 完整 ADB 认证与用户空间识别 | 在 iOS Keychain 生成并持久化 RSA-2048 密钥，完成标准 ADB `AUTH` 签名与公钥发送（兼容 `0x01000001` 免校验模式），读取机型、Android 版本、分辨率、`pm list users` 用户空间及已安装相关包名 |
| 领克 900 多屏安装与配权 | 支持按 `--user 12`（中控）/ `13`（副驾）/ `100`（后排娱乐屏）或默认空间执行 `pm install -r -d`，安装 `uk.xuewan.lightbox` 后可自动核验包路径、开启 `SYSTEM_ALERT_WINDOW` 悬浮窗权限并拉起后台服务；也支持选取本机任意 `.apk` 安装 |
| 相机实时扫码 & 照片读码 | 支持相机实时扫描及从相册识别二维码，自动解析车机绑定 URL、热点 Wi-Fi 二维码、ADB 无线配对二维码与 JSON 数据 |
| 运行日志与密钥管理 | 实时记录时间戳日志（可一键复制用于实车排障），支持查看/复制/重置本机 ADB RSA 指纹 |

领克 900 2.5.0.0 实车授权策略，以及绑定后的远程查看（WebRTC）、行车记录仪与灯语业务接口仍需实车验证。[手机端功能范围](../docs/mobile-scope.md) · [独立协议验证](../protocol-verifier/README.md)

## 在 Mac 上运行

从仓库根目录用 Xcode 27.2 打开 `ios-app/LightboxTrial.xcodeproj`，选择 **LightboxTrial** 与目标模拟器或真机运行。在真机上测试时，需允许系统弹出的局域网和相机权限。[Apple 局域网隐私说明](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)

```sh
swift test --package-path ios-app/Core
xcodebuild -project ios-app/LightboxTrial.xcodeproj -scheme LightboxTrial \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

## GitHub 自动构建与发布

- 每次推送到 `main` 或在 **Actions → iOS Trial → Run workflow** 手动触发时，会自动运行 Swift 协议单元测试、编译 arm64 真机 IPA 并校验结构，并在 `iPhone Duo` 和 `iPhone 17` 模拟器上启动验证。
- 推送 `v*` 标签（例如 `v0.2.0`）时，工作流会在全部验证通过后自动创建 GitHub Release 并上传 `LightboxTrial-unsigned.ipa` 和 `LightboxTrial-unsigned.ipa.sha256`，下载后可直接导入 SideStore 签名安装。

# 车机连接 iOS 试用版

这是以 LIGHTBOX 手机端测试为目标的独立 SwiftUI 应用。普通 iPhone 的最低系统版本为 iOS 16.0。构建使用 iOS 27.2 SDK，供 iPhone Duo 的内外屏动态布局使用。当前版本为 0.1.0。[Apple 的 iPhone Duo 适配说明](https://developer.apple.com/iphone-duo/prepare/)

| 能力 | 试用方式 |
| --- | --- |
| 局域网连接 | 手动输入已授权测试设备的 IPv4 和端口，读取标准 ADB 首包。遇到认证或 TLS 请求会结束测试，显示结果 |
| APK 指纹 | 在系统文件选择器选取一个 APK，查看文件名、字节数和 SHA-256 |
| 二维码预览 | 在照片选择器选取一张包含 QR 码的照片，在本机查看解码文本 |

连接测试覆盖通用 ADB 握手。领克 900 2.5.0.0 的配对、车机安装和其他车机接口仍在验证阶段。[手机端功能范围](../docs/mobile-scope.md) · [独立协议验证](../protocol-verifier/README.md)

## 在 Mac 上运行

从仓库根目录用 Xcode 27.2 打开 `ios-app/LightboxTrial.xcodeproj`。选择 **LightboxTrial** 和一个 iOS 模拟器，点击运行。连接测试可使用本机已启动的 Android 测试模拟器的回环 ADB 端口。在 iPhone 上测试局域网时，需允许系统弹出的局域网访问权限。[Apple 局域网隐私说明](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)

```sh
swift test --package-path ios-app/Core
xcodebuild -project ios-app/LightboxTrial.xcodeproj -scheme LightboxTrial \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

## GitHub 构建

在私有仓库的 **Actions → iOS Trial → Run workflow** 手动触发。工作流运行 Swift 核心测试，在 iOS 27.2 的 iPhone Duo 和 iPhone 17 模拟器上安装并启动应用，然后构建 arm64 真机 IPA 并上传 SHA-256 校验文件。下载 `LightboxTrial-unsigned.ipa` 后可在 SideStore 中签名安装。两款模拟器的启动测试用于验证基础兼容性，Duo 折叠切换和车机功能需在对应设备上验证。私有 macOS runner 使用账户当月的 Actions 计算额度。[GitHub Actions 用量说明](https://docs.github.com/en/billing/concepts/product-billing/github-actions)

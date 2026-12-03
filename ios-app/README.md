# 车机连接 iOS 试用版

这是以 LIGHTBOX 手机端测试为目标的独立 SwiftUI 应用。支持 iOS 16 及以上，当前版本为 0.1.0。

| 能力 | 试用方式 |
| --- | --- |
| 局域网连接 | 手动输入已授权测试设备的 IPv4 和端口，读取标准 ADB 首包。遇到认证或 TLS 请求会结束测试，显示结果 |
| APK 指纹 | 在系统文件选择器选取一个 APK，查看文件名、字节数和 SHA-256 |
| 二维码预览 | 在照片选择器选取一张包含 QR 码的照片，在本机查看解码文本 |

连接测试覆盖通用 ADB 握手。领克 900 2.5.0.0 的配对、车机安装和其他车机接口仍在验证阶段。[手机端功能范围](../docs/mobile-scope.md) · [独立协议验证](../protocol-verifier/README.md)

## 在 Mac 上运行

从仓库根目录用 Xcode 打开 `ios-app/LightboxTrial.xcodeproj`。选择 **LightboxTrial** 和一个 iOS 模拟器，点击运行。连接测试可使用本机已启动的 Android 测试模拟器的回环 ADB 端口。在 iPhone 上测试局域网时，需允许系统弹出的局域网访问权限。[Apple 局域网隐私说明](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)

```sh
swift test --package-path ios-app/Core
xcodebuild -project ios-app/LightboxTrial.xcodeproj -scheme LightboxTrial \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

## GitHub 构建

私有仓库的 **iOS Trial** 工作流由手动运行触发。该工作流运行 Swift 核心测试、编译模拟器与真机目标，再上传 `LightboxTrial-unsigned.ipa`。产物未经签名，使用 Xcode 或 SideStore 流程签名后才能安装。GitHub 的私有 macOS runner 从账户的 Actions 额度扣除，用完后可能计费。[GitHub Actions 用量说明](https://docs.github.com/en/actions/concepts/billing-and-usage)

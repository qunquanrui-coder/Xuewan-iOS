# iOS 移植可行性

项目以现有 Android 手机客户端的功能为目标，车机应用由原有渠道提供。MAX 原包只在需要核验指定发布包或实测该版本安装时使用。各功能的证据与待验证项见[手机端功能范围](mobile-scope.md)。

非越狱 iOS 应用具备用系统文件选择器读取用户指定文件、经许可访问局域网的能力。因此，如果目标车机开放受支持的安装接口，设备发现、文件选择、上传进度和日志有原生实现路径。Bonjour 发现需要配置对应服务类型，通用组播和广播在 iOS 上还受到 entitlement 限制。具体权限取决于最终验证的发现方式。[Apple 局域网隐私文档](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy) · [Apple SwiftUI 文件选择接口](https://developer.apple.com/documentation/swiftui/view/fileimporter(ispresented:allowedcontenttypes:oncompletion:))

目标固件为领克 900 的 `900 2.5.0.0`。模拟器测试已确认 Android 手机端以 ADB 发现和识别安装目标。若 iOS 端承担安装发起，需在目标固件或厂商支持的测试环境中核实授权方式、文件传输和允许安装的范围。[动态测试记录](../tests/emulator-3.6.7.md) · [固件核查记录](protocol-analysis.md#领克-900-2500)

独立的本机验证程序已收到 Android 15 模拟器的标准 ADB 连接响应，并通过认证请求和 TLS 升级请求的停止测试。发布方已列出中控版本 3.7.0 / build 118，当前公开下载入口尚未提供可独立核验的中控原包。[独立协议程序与测试](../protocol-verifier/README.md) · [中控包获取记录](../car-original/README.md)

SideStore 可以用于分发签名后的 iOS 客户端，车机端是否允许安装取决于车机的授权和安装策略。[SideStore 文档](https://docs.sidestore.io/docs/intro)

## 开源代码初筛

以下仓库仅作为标准 Android 调试互操作的备选。已查看 GitHub 文件索引和仓库元数据，未执行候选库的测试或在领克 900 上验证。日期为 GitHub API 记录的最后推送日期。

| 仓库 | 许可证和维护 | 初筛判断 |
| --- | --- | --- |
| [h33h/iadb-ios](https://github.com/h33h/iadb-ios) | MIT，2026-09-26 推送，未归档 | `ADBCore` 与测试分目录，公开了连接、发现、配对和协议测试以及构建工作流。适合优先验证标准 ADB 互操作，接入前还需审核依赖与目标系统兼容性。 |
| [lionlggnd/ADBClient-iOS](https://github.com/lionlggnd/ADBClient-iOS) | GPL-3.0，2026-10-29 推送，未归档 | SwiftUI 应用包含 APK 安装和 IPA 构建工作流。可参考功能设计，复用源码前需评估分发义务。 |
| [akshaynexus/SwiftADB](https://github.com/akshaynexus/SwiftADB) | 公开文件索引未发现许可证，2026-06-17 推送，未归档 | Swift Package 带有公钥编码和配对算法测试。许可证明确前暂不引入。 |

## 手机端功能验证顺序

1. 以原版客户端逐项核对入口、正常状态和异常提示，梳理车辆绑定及各项功能的授权条件。
2. 在支持用户授权的环境中验证所需通信，先核对配对与只读连接。若 iOS 端负责发起安装，再验证原有渠道提供的、车机明确允许的样例 APK。
3. 根据已验证的行为实现 SwiftUI 客户端，在 Mac 上用 Xcode 编译，并在 iPhone 上验证相应权限及 SideStore 安装。

当前没有经过验证的车机上传或安装能力，也没有 Xcode 构建物或可交付 IPA。

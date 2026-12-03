# iOS 移植可行性

非越狱 iOS 应用具备用系统文件选择器读取用户指定文件、经许可访问局域网的能力。因此，如果目标车机开放受支持的安装接口，设备发现、文件选择、上传进度和日志有原生实现路径。Bonjour 发现需要配置对应服务类型，通用组播和广播在 iOS 上还受到 entitlement 限制。具体权限取决于最终验证的发现方式。[Apple 局域网隐私文档](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy) · [Apple SwiftUI 文件选择接口](https://developer.apple.com/documentation/swiftui/view/fileimporter(ispresented:allowedcontenttypes:oncompletion:))

目标固件为领克 900 的 `900 2.5.0.0`。模拟器测试已确认 Android 手机端以 ADB 发现和识别设备。进入安装功能开发还需要在目标固件或厂商支持的测试环境中核实第三方客户端的授权方式、文件传输和允许安装的范围。[动态测试记录](../tests/emulator-3.6.7.md) · [固件核查记录](protocol-analysis.md#领克-900-2500)

独立的本机验证程序已收到 Android 15 模拟器的标准 ADB 连接响应，并通过认证请求和 TLS 升级请求的停止测试。发布方已列出中控版本 3.7.0 / build 118，当前公开下载入口尚未提供可独立核验的中控原包。[独立协议程序与测试](../protocol-verifier/README.md) · [中控包获取记录](../car-original/README.md)

SideStore 可以用于分发签名后的 iOS 客户端，车机端是否允许安装取决于车机的授权和安装策略。[SideStore 文档](https://docs.sidestore.io/docs/intro)

## 开源代码初筛

以下仓库仅作为标准 Android 调试互操作的备选。已查看 GitHub 文件索引和仓库元数据，未执行候选库的测试或在领克 900 上验证。日期为 GitHub API 记录的最后推送日期。

| 仓库 | 许可证和维护 | 初筛判断 |
| --- | --- | --- |
| [h33h/iadb-ios](https://github.com/h33h/iadb-ios) | MIT，2026-09-26 推送，未归档 | `ADBCore` 与测试分目录，公开了连接、发现、配对和协议测试以及构建工作流。适合优先验证标准 ADB 互操作，接入前还需审核依赖与目标系统兼容性。 |
| [lionlggnd/ADBClient-iOS](https://github.com/lionlggnd/ADBClient-iOS) | GPL-3.0，2026-10-29 推送，未归档 | SwiftUI 应用包含 APK 安装和 IPA 构建工作流。可参考功能设计，复用源码前需评估分发义务。 |
| [akshaynexus/SwiftADB](https://github.com/akshaynexus/SwiftADB) | 公开文件索引未发现许可证，2026-06-17 推送，未归档 | Swift Package 带有公钥编码和配对算法测试。许可证明确前暂不引入。 |

## 恢复开发时的验证顺序

1. 核对车型、固件及屏幕对应的受支持接口，验证用户可以明确授权和撤销。
2. 在许可的独立测试环境观察发现和授权结果。先通过只读连接，再测试由车机明确允许的样例 APK，并核对失败、取消、断线及重试结果。
3. 在 Mac 的 Xcode 中实现并编译 SwiftUI 客户端，在 iPhone 校验文件访问和局域网权限，然后验证 SideStore 签名与安装。
4. 基础安装功能通过后，独立评估应用市场和更新来源。

当前没有经过验证的车机上传或安装能力，也没有 Xcode 构建物或可交付 IPA。

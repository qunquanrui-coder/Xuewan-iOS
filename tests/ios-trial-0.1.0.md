# 2026-12-03 iOS 试用版 0.1.0 测试记录

构建提交为 `313fb1d7fe1e74cb0d7b2344d4728d7be62b8b24`。GitHub Actions 使用 `xcode-27` 标准托管 macOS ARM64 runner 和 Xcode 27.2（27B52）。[构建日志](https://github.com/qunquanrui-coder/Xuewan-iOS/actions/runs/47054165588/job/144073289148) · [私有预发布版本](https://github.com/qunquanrui-coder/Xuewan-iOS/releases/tag/v0.1.0)

| 检查 | 结果 |
| --- | --- |
| Swift 握手测试 | 5 项通过 |
| Python 回环握手测试 | 6 项通过 |
| iPhone Duo | 在 `iOS-27-2-iPhone19-4` 上安装并启动，日志进程 ID 为 `6992` |
| iPhone 17 | 在 `iOS-27-2` 上安装并启动，日志进程 ID 为 `8396` |
| 真机 IPA | ZIP CRC 通过，Mach-O 为 iOS arm64，SDK 为 27.2，最低系统为 iOS 16.0 |
| 发布附件 | GitHub 返回的文件大小和摘要与本地校验结果一致 |

`LightboxTrial-unsigned.ipa` 为 122343 字节，SHA-256 为 `0384b65b7a2c824e4a0b86f312efbdb3b91d00da9eac2497ab1ced6b6ea749a1`。

首次运行按通用运行环境标识查找 Duo 失败。第二次运行根据模拟器设备名称和实际可用的运行环境选择设备后通过。[首次构建日志](https://github.com/qunquanrui-coder/Xuewan-iOS/actions/runs/47053797593)

Duo 内外屏切换、SideStore 真机签名安装和领克 900 实车连接仍待验证。

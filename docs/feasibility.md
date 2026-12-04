# iOS 移植可行性与实现记录

本项目已完整实现面向领克 900（`900 2.5.0.0` / Flyme Auto 2.5）的原生 Swift + SwiftUI iOS 客户端（`Xuewan-iOS`），覆盖原版 Android LIGHTBOX 手机端（`3.6.7 / build 43`）全部可在 iOS 沙盒内合规落地的能力，详见 [手机端功能范围](mobile-scope.md) 与 [iOS 应用说明](../ios-app/README.md)。

## 技术路线与边界

1. **纯 Swift 洁净室 ADB 协议实现**：未引入任何第三方 GPL 或无许可证 ADB 开源库；客户端完全基于 Apple `Network.framework` + `CryptoKit` / `Security` 实现标准经典 ADB TCP（5555）握手、Keychain RSA-2048 认证、`sync:` 32 KB 分片流式上传与 `pm install -S` 流式安装。
2. **官方授权边界**：不修改、不破解、不绕过车机端授权校验，也不禁/改原厂安装器；车机软件均来自学玩官方公开 OTA 与车机应用市场，或由车主自行导入本机 APK。
3. **iOS 系统平台边界**：
   - 手机通知同步车机 HUD（`NOTIFICATIONS`）受限于 iOS 沙盒隔离，系统禁止第三方应用读取其他 App 通知；
   - 手机镜像反控（`MIRROR`）受限于 iOS 不支持跨应用触控注入，实车建议直接使用 CarPlay / Flyme Link；
   - 行人停留预警的锁屏后台推送需要服务端接入 Apple APNs 推送证书，当前支持 App 内查看、配置、暂停与事件确认。
4. **交付与自签名分发**：GitHub Actions 使用 `xcode-27`（Xcode 27.2 / iOS 27.2 SDK）自动运行 Swift 协议单元测试、编译 arm64 无签名 IPA（最低支持 iOS 16.0，原生适配 iPhone Duo 分栏）并校验 `LC_RPATH` 与纯 `arm64` `WebRTC.framework`，同时提供全能签 / SideStore / AltStore 订阅源（`repo/apps.json`）。

# LIGHTBOX Android 安装协议分析

**2026-12-03。** 针对用户提供的 LIGHTBOX 手机端 3.6.7 / build 43。与发布方公布的 SHA-256、字节长度一致。Android SDK 的 `apksigner` 验证通过，验证输出见 [测试记录](../tests/phase-1.md)。

## APK 结构

- 包名 `uk.xuewan.lightbox.mobile`，最低 API 26，目标 API 35。Manifest 声明了网络、Wi-Fi 状态和 Android 本机请求安装软件包权限，且允许明文流量。权限和明文设置可用于多种业务，无法据此确定车机通信方式。
- ZIP 内有 377 个条目和 1 个顶层 `classes.dex`。Androguard 在 DEX 类定义表中数出 6 个类。JADX 得到了代理 Application、组件工厂、JNI 桥及其他加载类。JADX 生成的资源类等文件不计入 DEX 类定义数。另有原生库和不具备普通 DEX 文件头的资产。
- APK 包含 WebRTC 原生库和 OkHttp 附属资源。包内的这些组件无法证明用于安装。顶层 DEX 字符串中未命中脚本使用的 ADB、WebSocket、WebRTC 或 Android 发现 API 标记，应用受保护部分的实现仍未知。[检查脚本输出](../reverse-analysis/sample-3.6.7.json)

## 安装流程与证据

| 环节 | 目前能够确认的内容 | 仍待确认 |
| --- | --- | --- |
| 网络 | 发布方要求 Android 手机连接目标屏幕的热点。 | 手机与车机之间使用的协议、地址、端口和版本差异。 |
| 发现 | 手机端自动寻找车机，可在找到多个屏幕时选择目标。 | Bonjour/mDNS、广播或其他发现方式。 |
| 授权 | 指南描述首次安装连接需要在车机屏幕确认调试。安装后的车辆绑定另有二维码流程。 | 调试握手、密钥、授权生命周期及目标固件对第三方客户端的支持。 |
| 文件上传 | 手机端指南提供选择本地安装包的流程。 | 文件由谁发送、上传协议、进度来源和断点续传行为。 |
| 安装与更新 | 指南描述前排、后排对应版本的安装与更新，并记录可能出现的重启。 | 执行安装的服务、许可范围和失败回执。 |

来源为[学玩手机端安装和绑定指南](https://app.xuewan.uk/docs/lightbox-help.html?v=78#mobile-client)。

车机弹出的调试确认与 AOSP 文档描述的传统 ADB 授权现象一致，因此 **ADB 是候选协议**。学玩市场明确把本机 ADB 要求写在其单独发布的旧版车机安装助手上。针对当前手机端仍缺少可验证的握手或安装调用证据，无法由旧版助手的说明确认当前手机端使用 ADB、HTTP、WebSocket 或私有传输。[学玩车机安装助手条目](https://app.xuewan.uk/app/24) · [AOSP ADB Wi-Fi 架构](https://android.googlesource.com/platform/packages/modules/adb/+/refs/heads/main/docs/dev/adb_wifi.md)

## 领克 900 2.5.0.0

车主提供的「车辆软件版本」截图显示当前版本为 `900 2.5.0.0`。该车的升级说明在「应用生态」下列出了「无界应用」。学玩发布方将 2.5 系列列为适用安卓手机流程的版本，未提供 2.5.0.0 的独立认证或协议说明。[学玩手机端指南](https://app.xuewan.uk/docs/lightbox-help.html?v=78#mobile-client)

Flyme Auto 将「无界应用」描述为车机浏览器的应用下载能力，功能以具体车型实车为准。已查阅的 Flyme Auto 和领克资料未说明领克 900 2.5.0.0 是否提供车主可授权的手机端 APK 上传或安装接口。车机端使用说明可进一步确认「无界应用」支持的来源与安装范围。[Flyme Auto 2 官方说明](https://www.flymeauto.com/) · [领克 900 车型说明](https://www.lynkco.com.cn/cars/900)

## 实车条件

学玩市场将站内 APK 的用途限定为虚拟机或模拟器，其旧版说明还描述了借用白名单包名的情况。该说明适用于发布方描述的旧流程，本次静态检查无法判定新版手机流程是否沿用相同机制。领克 900 的产品页列有手机互联能力，当前查阅的公开资料还不足以确认这个车型的固件向第三方客户端开放 APK 安装。车机端是否弹出调试确认，与应用是否符合安装策略，需要分别取得证据。[学玩市场使用说明](https://app.xuewan.uk/#help) · [领克 900 产品页](https://www.lynkco.com.cn/cars/900)

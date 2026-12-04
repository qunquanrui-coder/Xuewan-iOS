# 车机连接（LIGHTBOX iOS 客户端）

面向领克 900（Flyme Auto 2.5）车主的原生 SwiftUI iOS 客户端，参照官方 LIGHTBOX Android 手机端（`3.6.7 / build 43`）实现全部授权能力。最低支持 **iOS 16.0**，采用 iOS 27.2 SDK 构建并原生适配 iPhone Duo 内外屏折叠切换。当前版本为 **1.0.0（Build 24 正式版）**。

| 能力模块 | 当前实现 |
| --- | --- |
| 官方 OTA 下载与离线安装 | 对接 `api.xuewan.uk` 公开 OTA 接口，支持 **LIGHTBOX MAX（中控）**、**后排吸顶屏**、**壁纸组件** 的流式下载、SHA-256 校验、离线缓存，以及 `user 12 / 13 / 100` 多屏 ADB 认证推送、悬浮窗配权与服务拉起 |
| 热点随机网关发现 & ADB 运维 | 支持 Android 11–15 随机热点网关自动探测、Bonjour 发现、Keychain RSA-2048 密钥、第三方应用管理（含清除数据 / 卸载残留清理）、HUD 无障碍安全增量开启 |
| 车机应用市场 | 对接学玩车机应用市场目录，支持分类搜索、图标展示、带进度下载（可取消）及一键推送安装到车机 |
| 行车记录仪热点下载 | 禁用蜂窝回退直连车机热点，支持扫码/手动连接、分类与视角筛选、在线预览（含异常提示）、3.6.7 字节完整性校验与保存到系统相册 |
| 车辆绑定与实时车况看板 | 支持相机/相册选图识码及 `lightbox://` 深链唤起、云端多车恢复切换、11 类车辆遥测全量中文看板、四轮胎压图示、离线缓存与定时自动刷新 |
| 远程灯语、内置灯效与远程查看 | 完整接入 `/rtc-v2` 安全信令（含 20 秒心跳保活与切后台自动释放）、灯语库播放/暂停/恢复/全停、车机内置灯效、凝视场景开关、WebRTC 实时多镜头查看（含车内 2 防镜像）与远程语音喊话（`mobile_mic`） |
| 灯语创作工作室 | 原生支持前灯 `364×28` / 后灯 `246×8`（左右相同 / 左右镜像 / 整条贯通 + 车标分区预览）、一键模板、相册图片与视频裁剪、静态 PNG / 动态 30fps H.264 MP4 打包、本地 ZIP 分享及车机热点推送 |
| 公告、行人预警与意见反馈 | 支持全部动态/官方公告切换、行人停留预警策略配置/暂停/事件确认，以及最多 3 张压缩 JPEG 配图的官方意见反馈 |

## 在 Mac 上构建与测试

```sh
swift test --package-path ios-app/Core
xcodebuild -project ios-app/LightboxTrial.xcodeproj -scheme LightboxTrial \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

## 全能签 / SideStore 订阅源

- **实时源**：`https://raw.githubusercontent.com/qunquanrui-coder/Xuewan-iOS/main/repo/apps.json`
- **国内镜像源（jsDelivr CDN）**：`https://cdn.jsdelivr.net/gh/qunquanrui-coder/Xuewan-iOS@main/repo/apps.json`

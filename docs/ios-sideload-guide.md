# iOS 免费自签名安装与自动续签指南（无需购买全能签）

本项目的 GitHub Releases 提供未签名的真机安装包 `LightboxTrial-unsigned.ipa`。使用自己的**普通免费 Apple ID** 即可零费用自签名安装到 iPhone / iPhone Duo（无需越狱，也无需花钱购买全能签、个人证书或企业签）。

> **免费 Apple ID 规则说明**：苹果对免费个人开发者签名的应用限制为 **7 天有效期**、同时最多激活 **3 个自签应用**。通过下面的 **SideStore + iOS 快捷指令自动化** 方案，首次用电脑装好后即可**彻底脱离电脑，每天/每几天自动在手机后台续签**，长期稳定使用。

---

## 方案一：SideStore + 本地回环 VPN + 快捷指令自动续签（首选 · 0 费用 · 脱离电脑）

### 第 1 步：首次安装 SideStore（仅此一步需要电脑）

1. **开启 iPhone 开发者模式**：
   - 将 iPhone 用数据线连接电脑，在手机上点「信任此电脑」。
   - 打开 iPhone **设置 → 隐私与安全性 → 开发者模式** 并开启（按提示重启一次）。
2. **电脑准备安装工具**：
   - 前往 SideStore 官方文档查看最新安装器与配对工具：[SideStore 官方安装指南](https://docs.sidestore.io/docs/installation/prerequisites)。
   - Windows 用户需安装苹果官网非微软商店版的 **iTunes** 与 **iCloud**；macOS 用户可直接使用 **AltServer** 或官方推荐的桌面安装器。
3. **将 SideStore 装到手机**：
   - 使用 AltServer / SideStore 安装器，输入你的免费 Apple ID（建议单独注册一个备用免费 Apple ID）将 **SideStore** 签名安装到 iPhone。
   - 在 iPhone 上进入 **设置 → 通用 → VPN 与设备管理**，信任你的 Apple ID 证书。
4. **生成并导入本机配对文件（Pairing File）**：
   - 使用 SideStore 官方说明中的配对工具（如 `idevice_pair` / `JitterbugPair`）在电脑连线状态下生成 `*.mobiledevicepairing` 文件。
   - 将该配对文件传到 iPhone「文件」App，打开 **SideStore** 按提示导入该配对文件。
5. **安装本地回环 VPN（免费）**：
   - 在 App Store 免费下载 SideStore 当前推荐的本地回环 VPN（如 **LocalDevVPN** 或 **StosVPN**，仅在本机回环用于自签通讯，不经过第三方代理服务器，也不消耗额外流量）。
   - 打开本地回环 VPN 并允许添加 VPN 配置。

---

### 第 2 步：在手机上安装「车机连接」（`LightboxTrial-unsigned.ipa`）

以后安装和更新**完全不需要电脑**：

1. 在 iPhone 浏览器打开本仓库的 [Releases 发布页](https://github.com/qunquanrui-coder/Xuewan-iOS/releases)，下载最新版的 **`LightboxTrial-unsigned.ipa`** 到「文件」App。
2. 先打开本地回环 VPN（**LocalDevVPN / StosVPN**）并开启连接（手机需连着**正常可上网的 Wi-Fi**，不能只用蜂窝 5G，也不能连无外网的车机热点）。
3. 打开 **SideStore** → 底部 **My Apps** → 点左上角 **`+`** → 选中刚下载的 `LightboxTrial-unsigned.ipa`。
4. 等待十几秒签名安装完成，桌面就会出现 **「车机连接」** 图标（与 SideStore 一样显示 `7 DAYS` 剩余有效期）。

> 后续发布新版本（例如 `v0.3.x`）时，同样直接下载新 IPA 在 SideStore 里点 `+` 覆盖安装即可，已保存的 ADB 密钥和官方包缓存不会丢失。

---

### 第 3 步：配置「全自动续签」（无需每周手动点）

利用 iPhone 自带的 **快捷指令（Shortcuts）→ 自动化**，让手机在晚上连 Wi-Fi 充电时自动刷新有效期，永远不会 7 天过期：

1. **新建一条快捷指令**（例如命名为 `SideStore自动续签`）：
   - 打开 iPhone 自带 **快捷指令** App → 点右上角 **`+`**，依次添加以下操作：
     1. **打开本地回环 VPN**：搜索 **LocalDevVPN**（或 **StosVPN**）→ 选择「连接 / Connect」操作（若该 VPN 无独立快捷指令动作，也可先用系统「设置 VPN → 连接」指向本地回环 VPN 配置）。
     2. **等待**：添加「等待 `4` 秒」，让本地隧道建立稳定。
     3. **刷新所有应用**：搜索 **SideStore** → 选择 **「Refresh All Apps / 刷新所有 App」**。
     4. **等待并收尾（可选）**：等待 `20` 秒后断开本地回环 VPN。
   - 建好后先手动点一次运行，确认在连着 Wi-Fi 时能正常把剩余天数刷新回 `7 DAYS` 且无弹窗拦截。
2. **添加定时自动化**：
   - 切换到快捷指令底部 **「自动化」** → 点 **`+`** → 选 **「特定时间」**。
   - 时间设为每天或每 3 天凌晨（例如 **`03:30`**，此时手机通常在家连着 Wi-Fi）。
   - **关键设置**：务必选择 **「立即运行」**（不要选“运行前确认”），关闭「运行时通知」。
   - 下一步选择刚才建好的 **`SideStore自动续签`**，点完成即可！

> **进阶提示**：你也可以再加一条「连接家庭 Wi-Fi 时触发」或「接入电源时触发」的自动化作为双保险。

---

## 方案二：如果你常开 Windows / Mac 电脑（免费备选）

如果不想折腾本地回环 VPN，也可以用以下同样 **0 费用** 的电脑辅助自动续签工具：

- **AltStore Classic**（[altstore.io](https://altstore.io/)）：电脑安装免费版 AltServer 并开启「Wi-Fi 同步」，只要 iPhone 和电脑在同一个 Wi-Fi 下，AltStore 会自动后台续签。
- **Sideloadly**（[sideloadly.io](https://sideloadly.io/)）：免费支持 Wi-Fi 自动续签（勾选 *Enable Wi-Fi Sideloading* 与 *Auto Refresh*）。

---

## 常见问题排查

| 问题现象 | 解决办法 |
| --- | --- |
| 续签时报错无法连接 / 超时 | 确认两件事：1）手机连的是**有外网的 Wi-Fi**（纯 5G 或车机无网热点无法续签）；2）**LocalDevVPN / StosVPN** 已处于已连接状态。 |
| 后台跑快捷指令续签卡住 | 打开 **SideStore → Settings（设置）**，尝试关闭或切换 **On-Device Anisette** 选项，或将快捷指令里「等待」时间从 4 秒调到 5 秒。 |
| 快捷指令里提示「未知操作」 | 删除该条红色失效块，重新搜索 **SideStore** 并拖入 **Refresh All Apps** 即可。 |
| 提示免费 Apple ID 最多只能激活 3 个 App | SideStore 本身占 1 个名额，还可同时装 2 个自签 App（装「车机连接」完全够用）；如果确实需要装更多免费自签 App，可配合免费开源的 [LiveContainer](https://github.com/LiveContainer/LiveContainer) 使用。 |
| 超过 7 天忘了续签打不开 | **不要卸载 App！** 否则缓存和设置会清空。直接打开电脑用 AltServer 重新把 SideStore 覆盖装回手机，再打开 SideStore 刷新「车机连接」即可完整恢复数据。 |

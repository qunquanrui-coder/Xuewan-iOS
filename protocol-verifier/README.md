# 独立 ADB 协议验证

`probe.py` 适用于当前项目启动的虚拟设备和本地测试夹具。它向显式指定的 IPv4 回环端口发送一个标准的 ADB 初始连接帧，读取限定长度的首包，报告对端返回连接响应、认证请求或 TLS 升级请求。收到首包即关闭，结果仅含首包类型、长度和协商版本。

Windows 上从项目根目录运行。

```powershell
python -m unittest discover -s .\protocol-verifier -v
python .\protocol-verifier\probe.py --port 5569
```

第二条命令需要本机 Android Emulator 实例占用控制台端口 5568，且其相邻 ADB 端口 5569 已启动。请根据自有测试实例选择相应端口。程序无需调用 ADB CLI。

## 2026-12-03 实测

| 用例 | 结果 |
| --- | --- |
| 真实 Android 15 模拟器，用 Emulator 37.3.10.0 启动 | 成功收到 `CNXN`，版本 `0x01000001`，首包负载 390 字节。 [响应记录](../tests/evidence/adb-lab-reply.json) |
| 本地测试夹具返回 `AUTH` 或 `STLS` | 识别并结束连接，夹具验证客户端未发送下一帧 |
| 本地夹具的正常连接、校验错误、截断或超长消息 | 4 项通过，总计 6 项自动测试通过 |

手机客户端的 [ADB 对照实验](../tests/emulator-3.6.7.md)与独立程序验证的范围均为连接和设备发现。iOS 的 Network framework 能建立 TCP 连接，为移植这部分提供了公开 API。实际的 iOS 局域网访问、领克 900 2.5.0.0 的车机授权、APK 上传和安装仍待验证。[AOSP 协议](https://android.googlesource.com/platform/packages/modules/adb/+/refs/heads/main/docs/dev/protocol.md) · [AOSP 校验和实现](https://android.googlesource.com/platform/packages/modules/adb/+/c793034832edaf23f71341a66d02009cf2ccca41/adb.cpp) · [Apple Network framework](https://developer.apple.com/documentation/network/nwconnection)

# 2026-12-03 第一阶段测试记录

环境为 Windows，工具版本为 Python 3.11.6、Androguard 4.1.3、JADX 1.5.7、Android SDK Build Tools 35.0.0。

| 实测项 | 结果 |
| --- | --- |
| 比对附件副本与官网字节数和 SHA-256 | 通过，两者一致 |
| 检查 ZIP 的全部条目 CRC | 通过 |
| JADX 解码 Manifest 和反编译外层类 | 通过，进程退出码为 0 |
| 脚本正向检查 | 通过，复核版本、包名、DEX 类定义数和证书指纹，重新运行产生相同 JSON |
| 脚本反向检查 | 通过，正确处理摘要不符、摘要格式错误、文件缺失和无效 ZIP |
| apksigner 验证 | 通过，v2 和 v3 验证为真，证书指纹与静态报告一致 |
| Git 中原始 APK 的忽略规则 | 通过 |

## 签名验证输出

```text
Verifies
Verified using v1 scheme (JAR signing): false
Verified using v2 scheme (APK Signature Scheme v2): true
Verified using v3 scheme (APK Signature Scheme v3): true
Verified using v3.1 scheme (APK Signature Scheme v3.1): false
Verified using v4 scheme (APK Signature Scheme v4): false
Verified for SourceStamp: false
Number of signers: 1
Signer #1 certificate DN: CN=test
Signer #1 certificate SHA-256 digest: baf80393e479e0b130130900f83ddf4cd4fc8ed290cfe20a3d37f511d1dae185
Signer #1 key algorithm: RSA
Signer #1 key size (bits): 2048
```

静态报告的 `signing_data_present.v1` 表示有 JAR 签名数据。上面的 apksigner 结果是在其默认设置和 APK 所支持平台区间内得出。发版文件的一致性由发布方公布的文件哈希另行核对。

本轮覆盖静态检查。Android App 的运行与设备发现另有[模拟器测试记录](emulator-3.6.7.md)。座舱台架、实车授权与安装、Xcode 编译和 SideStore 安装均待验证。

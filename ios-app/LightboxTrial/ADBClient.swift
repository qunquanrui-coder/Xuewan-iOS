import Dispatch
import Foundation
import Network

enum ADBClientError: LocalizedError {
    case invalidEndpoint
    case connectionTimedOut
    case authorizationTimedOut
    case tlsRequired
    case unexpectedResponse(String)
    case streamRejected(String)
    case streamClosed
    case syncFailed(String)
    case disconnected
    case fileUnreadable
    case protocolError(String)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "IPv4 地址或端口无效。"
        case .connectionTimedOut:
            return "连接或响应超时，请确认已连接车机热点并允许 iOS 局域网权限。"
        case .authorizationTimedOut:
            return "等待车机确认调试授权超时（60 秒）。请查看车机屏幕弹窗后重试。"
        case .tlsRequired:
            return "对端要求 ADB TLS 加密（STLS），当前端口仅支持 Android 无线调试配对通道，请优先尝试经典 ADB TCP 端口（如 5555）。"
        case .unexpectedResponse(let detail):
            return "对端返回了意外的 ADB 消息：\(detail)"
        case .streamRejected(let dest):
            return "对端拒绝打开 ADB 通道：\(dest)"
        case .streamClosed:
            return "ADB 数据通道在传输完成前被关闭。"
        case .syncFailed(let detail):
            return "文件上传失败：\(detail)"
        case .disconnected:
            return "连接已断开。"
        case .fileUnreadable:
            return "无法读取所选的 APK 文件。"
        case .protocolError(let detail):
            return detail
        }
    }
}

struct ADBDeviceInfo: Equatable, Sendable {
    let endpoint: LocalEndpoint
    let protocolVersion: UInt32
    let peerMaxData: Int
    let banner: ADBDeviceBanner
    let manufacturer: String
    let model: String
    let androidVersion: String
    let buildDisplay: String
    let screenSize: String
    let lightboxPackages: [String]
    let users: [AndroidUserProfile]
}

private actor ADBStreamGate {
    private var locked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if !locked {
            locked = true
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        if waiters.isEmpty {
            locked = false
        } else {
            let next = waiters.removeFirst()
            next.resume()
        }
    }
}

struct ADBUninstallReport: Sendable {
    let output: String
    let verifiedClean: Bool
    let hadTransportError: Bool
}

final class ADBConnection: @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "app.xuewan.adb.session")
    private let streamGate = ADBStreamGate()
    private var protocolVersion: UInt32 = ADBMessage.legacyVersion
    private var peerMaxData: Int = 4096
    private var nextLocalId: UInt32 = 1
    private var closed = false
    private let stateLock = NSLock()
    private var _isAlive = false

    let endpoint: LocalEndpoint
    private(set) var banner: ADBDeviceBanner = ADBDeviceBanner(payload: Data())

    private func withStreamLock<T>(_ body: () async throws -> T) async throws -> T {
        await streamGate.acquire()
        do {
            let result = try await body()
            await streamGate.release()
            return result
        } catch {
            await streamGate.release()
            throw error
        }
    }

    var isAlive: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isAlive
    }

    private func setAlive(_ value: Bool) {
        stateLock.lock()
        _isAlive = value
        stateLock.unlock()
    }

    private init(endpoint: LocalEndpoint, connection: NWConnection) {
        self.endpoint = endpoint
        self.connection = connection
    }

    private static func makeTCPParameters(for host: String) -> NWParameters {
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        tcpOptions.enableKeepalive = true
        tcpOptions.keepaliveIdle = 10
        tcpOptions.keepaliveInterval = 5
        tcpOptions.keepaliveCount = 3
        let params = NWParameters(tls: nil, tcp: tcpOptions)
        // Never route private LAN/hotspot IPv4 addresses over cellular (5G) when car Wi-Fi has no internet.
        if !host.hasPrefix("127.") {
            params.prohibitedInterfaceTypes = [.cellular]
        }
        return params
    }

    static func connect(
        to endpoint: LocalEndpoint,
        identity: ADBKeyStore.Identity,
        onStatus: @escaping @Sendable (String) -> Void
    ) async throws -> ADBConnection {
        guard let ipv4 = IPv4Address(endpoint.host),
              let port = NWEndpoint.Port(rawValue: endpoint.port) else {
            throw ADBClientError.invalidEndpoint
        }
        let params = makeTCPParameters(for: endpoint.host)
        let nwConn = NWConnection(host: .ipv4(ipv4), port: port, using: params)
        let session = ADBConnection(endpoint: endpoint, connection: nwConn)
        do {
            onStatus("正在建立 TCP 连接 \(endpoint.host):\(endpoint.port)…")
            try await session.waitUntilReady(timeout: 6)
            session.setAlive(true)
            session.installLifecycleMonitor()
            onStatus("TCP 已连上，正在发送 ADB CNXN 握手…")
            try await session.send(ADBMessage.connect())

            var sentSignature = false
            var sentPublicKey = false

            while true {
                let waitTimeout: TimeInterval = sentPublicKey ? 60 : 8
                let message = try await session.readMessage(timeout: waitTimeout, isAuthorizationWait: sentPublicKey)
                switch message.command {
                case .cnxn:
                    session.protocolVersion = message.arg0
                    session.peerMaxData = max(4096, min(Int(message.arg1), Int(ADBMessage.defaultMaxData)))
                    session.banner = ADBDeviceBanner(payload: message.payload)
                    let stateLower = session.banner.state.lowercased()
                    if !stateLower.isEmpty && stateLower != "device" {
                        throw ADBClientError.protocolError("对端当前处于 \(session.banner.state) 状态，无法执行安装或管理命令。")
                    }
                    onStatus("ADB 握手完成：\(session.banner.displayName)")
                    return session

                case .auth:
                    guard message.arg0 == ADBAuthType.token.rawValue else {
                        throw ADBClientError.unexpectedResponse("AUTH arg0=\(message.arg0)")
                    }
                    if !sentSignature {
                        sentSignature = true
                        onStatus("对端要求 ADB 认证，正在使用本机 RSA 密钥签名…")
                        let signature = try ADBKeyStore.signToken(message.payload, with: identity)
                        try await session.send(ADBMessage.authSignature(signature))
                    } else if !sentPublicKey {
                        sentPublicKey = true
                        onStatus("设备尚未信任本机密钥，已发送公钥。请在车机/Android 屏幕上点击“允许调试”（等待最多 60 秒）…")
                        try await session.send(ADBMessage.authPublicKey(identity.adbPublicKeyPayload))
                    } else {
                        throw ADBClientError.unexpectedResponse("发送公钥后仍持续收到 AUTH TOKEN")
                    }

                case .stls:
                    throw ADBClientError.tlsRequired

                default:
                    throw ADBClientError.unexpectedResponse("\(message.command)")
                }
            }
        } catch {
            session.disconnect()
            throw error
        }
    }

    func disconnect() {
        setAlive(false)
        queue.async { [weak self] in
            guard let self, !self.closed else { return }
            self.closed = true
            self.connection.stateUpdateHandler = nil
            self.connection.cancel()
        }
    }

    private func installLifecycleMonitor() {
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.setAlive(false)
            case .ready:
                self?.setAlive(true)
            default:
                break
            }
        }
    }

    func fetchDeviceInfo() async throws -> ADBDeviceInfo {
        let script = [
            "echo MFR=$(getprop ro.product.manufacturer)",
            "echo MDL=$(getprop ro.product.model)",
            "echo REL=$(getprop ro.build.version.release)",
            "echo BLD=$(getprop ro.build.display.id)",
            "echo WMS=$(wm size 2>/dev/null | tr '\\n' ' ')",
            "echo PKG=$(pm list packages 2>/dev/null | grep -iE 'lightbox|xuewan' | tr '\\n' ',')",
        ].joined(separator: "; ")

        let output = (try? await runShell(script, timeout: 12)) ?? ""
        var map: [String: String] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1)
            if parts.count == 2 {
                map[String(parts[0]).trimmingCharacters(in: .whitespaces)] =
                    String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        let packages = (map["PKG"] ?? "")
            .split(separator: ",")
            .map { $0.replacingOccurrences(of: "package:", with: "").trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        let usersOutput = (try? await runShell("pm list users 2>/dev/null", timeout: 10)) ?? ""
        let users = ADBUserProfileParser.parse(usersOutput)

        return ADBDeviceInfo(
            endpoint: endpoint,
            protocolVersion: protocolVersion,
            peerMaxData: peerMaxData,
            banner: banner,
            manufacturer: map["MFR"].flatMap { $0.isEmpty ? nil : $0 } ?? "未知",
            model: map["MDL"].flatMap { $0.isEmpty ? nil : $0 } ?? (banner.model ?? "未知设备"),
            androidVersion: map["REL"].flatMap { $0.isEmpty ? nil : $0 } ?? "未知",
            buildDisplay: map["BLD"].flatMap { $0.isEmpty ? nil : $0 } ?? "未知",
            screenSize: map["WMS"].flatMap { $0.isEmpty ? nil : $0 } ?? "未知",
            lightboxPackages: packages,
            users: users
        )
    }

    func runShell(_ command: String, timeout: TimeInterval = 30) async throws -> String {
        try await withStreamLock {
            let localId = allocateLocalId()
            let remoteId = try await openStream(localId: localId, destination: "shell:\(command)", timeout: 10)
            var collected = Data()

            while true {
                try Task.checkCancellation()
                let msg = try await readMessage(timeout: timeout)
                guard msg.arg1 == localId else { continue }
                switch msg.command {
                case .wrte:
                    collected.append(msg.payload)
                    try await send(ADBMessage.okay(localId: localId, remoteId: remoteId))
                case .clse:
                    try? await send(ADBMessage.close(localId: localId, remoteId: remoteId))
                    return String(decoding: collected, as: UTF8.self)
                case .okay:
                    continue
                default:
                    continue
                }
            }
        }
    }

    func pushAndInstallAPK(
        from fileURL: URL,
        remoteFileName: String? = nil,
        targetUserId: Int? = nil,
        postSetupPackageKind: OfficialCarPackageKind? = nil,
        onStatus: @escaping @Sendable (String) -> Void,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws -> String {
        let scoped = fileURL.startAccessingSecurityScopedResource()
        defer { if scoped { fileURL.stopAccessingSecurityScopedResource() } }

        guard let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true,
              let totalSize = values.fileSize,
              totalSize > 0 else {
            throw ADBClientError.fileUnreadable
        }

        let remotePath = ADBSyncProtocol.safeRemoteAPKPath(fileName: remoteFileName ?? fileURL.lastPathComponent)
        // Remove the target path plus any partial uploads left behind by earlier interrupted pushes.
        _ = try? await runShell("rm -f '\(remotePath)' /data/local/tmp/xuewan_*.apk", timeout: 10)

        onStatus("正在通过 ADB sync 上传至 \(remotePath)（\(ByteCountFormatter.string(fromByteCount: Int64(totalSize), countStyle: .file))）…")
        do {
            try await pushFile(fileURL: fileURL, totalBytes: Int64(totalSize), remotePath: remotePath, onProgress: onProgress)
        } catch {
            if isAlive {
                _ = try? await runShell("rm -f '\(remotePath)'", timeout: 10)
            }
            throw error
        }

        // Ensure world-readable permissions and strictly verify remote file size matches local size exactly.
        let verifyOutput = try await runShell(
            "chmod 644 '\(remotePath)' 2>&1; SIZE=$(wc -c < '\(remotePath)' 2>/dev/null); RC=$?; echo __SIZE__=$SIZE; echo __RC__=$RC",
            timeout: 15
        )
        let trimmedVerify = verifyOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        onStatus("远端文件校验：\(trimmedVerify.replacingOccurrences(of: "\n", with: " | "))")

        var parsedRC: Int?
        var parsedRemoteSize: Int?
        for rawLine in trimmedVerify.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("__RC__=") {
                parsedRC = Int(line.dropFirst("__RC__=".count).trimmingCharacters(in: .whitespaces))
            } else if line.hasPrefix("__SIZE__=") {
                let digits = line.dropFirst("__SIZE__=".count).trimmingCharacters(in: .whitespaces)
                parsedRemoteSize = Int(digits)
            }
        }
        guard parsedRC == 0, let remoteSize = parsedRemoteSize, remoteSize == totalSize else {
            _ = try? await runShell("rm -f '\(remotePath)'", timeout: 10)
            let actualDesc = parsedRemoteSize.map { "\($0) 字节" } ?? "无法读取（rc=\(parsedRC.map(String.init) ?? "unknown")）"
            throw ADBClientError.syncFailed("远端文件完整性校验失败：本地 \(totalSize) 字节，车机实际 \(actualDesc)（请检查车机空间或重试）。")
        }

        // Use standard `pm install -S <size> < file` streaming install first so PackageManagerShellCommand
        // streams bytes directly into PackageInstaller.Session instead of calling ApkAssets.nativeLoadFd on /data/local/tmp.
        let userArg = targetUserId.map { "--user \($0) " } ?? ""
        let streamInstallCmd = "pm install \(userArg)-r -d -S \(totalSize) < '\(remotePath)' 2>&1"
        onStatus(targetUserId.map { "上传校验通过，正在流式安装到 user \($0)…" } ?? "上传校验通过，正在流式执行 pm install…")

        let installResult: Result<String, Error>
        do {
            let output = try await runShell(streamInstallCmd, timeout: 180)
            installResult = .success(output.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            installResult = .failure(error)
        }
        _ = try? await runShell("rm -f '\(remotePath)'", timeout: 10)
        var summary = try installResult.get()

        if let setupKind = postSetupPackageKind, summary.localizedCaseInsensitiveContains("Success") {
            let userId = targetUserId ?? setupKind.defaultTargetUserId
            switch setupKind {
            case .lightboxMax:
                onStatus("安装成功，正在校验并开启 user \(userId) 的中控悬浮窗权限与服务…")
                let postSummary = await configureLightboxPostInstall(userId: userId)
                summary += "\n" + postSummary
            case .lightboxRear:
                onStatus("安装成功，正在校验并开启 user \(userId) 的后排悬浮球权限与服务…")
                let postSummary = await configureLightboxRearPostInstall(userId: userId)
                summary += "\n" + postSummary
            case .lightboxWallpaper:
                break
            }
        }
        return summary
    }

    /// Thoroughly removes a Lightbox package and any multi-user uninstall residue so a cleanly signed official APK can be installed.
    func uninstallPackageCompletely(
        packageName: String,
        knownUsers: [AndroidUserProfile]
    ) async throws -> ADBUninstallReport {
        let allowed = Set(OfficialCarPackageKind.allCases.map(\.expectedPackageName))
        guard allowed.contains(packageName) else {
            throw ADBClientError.streamRejected("仅允许清理学玩 LIGHTBOX 相关包名：\(packageName)")
        }
        var lines: [String] = []
        var hadTransportError = false
        let userIds = Set(knownUsers.map(\.id) + [0, 12, 13, 100]).sorted()
        for uid in userIds {
            do {
                let out = try await runShell("pm uninstall --user \(uid) \(packageName) 2>&1", timeout: 15)
                let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
                lines.append("user \(uid): \(trimmed.isEmpty ? "无输出" : trimmed)")
            } catch {
                hadTransportError = true
                lines.append("user \(uid): 通信中断（\(error.localizedDescription)）")
            }
        }
        do {
            let globalOut = try await runShell("pm uninstall \(packageName) 2>&1", timeout: 20)
            let trimmedGlobal = globalOut.trimmingCharacters(in: .whitespacesAndNewlines)
            lines.append("全局残留清理: \(trimmedGlobal.isEmpty ? "无输出" : trimmedGlobal)")
        } catch {
            hadTransportError = true
            lines.append("全局残留清理: 通信中断（\(error.localizedDescription)）")
        }

        do {
            let checkRaw = try await runShell("pm list packages -u \(packageName) 2>&1; echo __EXIT__=$?", timeout: 10)
            var exitCode: Int?
            var bodyLines: [String] = []
            for rawLine in checkRaw.split(whereSeparator: \.isNewline) {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.hasPrefix("__EXIT__=") {
                    exitCode = Int(line.dropFirst("__EXIT__=".count).trimmingCharacters(in: .whitespaces))
                } else if !line.isEmpty {
                    bodyLines.append(line)
                }
            }
            let bodyText = bodyLines.joined(separator: " | ")
            let lowerBody = bodyText.lowercased()
            let hasErrorText = lowerBody.contains("error")
                || lowerBody.contains("exception")
                || lowerBody.contains("can't find service")
                || lowerBody.contains("inaccessible")
                || lowerBody.contains("permission denied")

            if exitCode != 0 || hasErrorText {
                lines.append("检查结果：结果未知（包管理复查返回异常 exit=\(exitCode.map(String.init) ?? "unknown")：\(bodyText.isEmpty ? "无输出" : bodyText)）")
                return ADBUninstallReport(output: lines.joined(separator: "\n"), verifiedClean: false, hadTransportError: true)
            }

            let stillPresent = bodyLines.contains { $0 == "package:\(packageName)" || $0.contains("package:\(packageName)") }
            if stillPresent {
                lines.append("检查结果：系统仍存在包记录（\(bodyText)）")
                return ADBUninstallReport(output: lines.joined(separator: "\n"), verifiedClean: false, hadTransportError: hadTransportError)
            } else if hadTransportError {
                lines.append("检查结果：复查确认当前无包记录（但部分空间清理时曾出现通信报错，建议核对上方明细）。")
                return ADBUninstallReport(output: lines.joined(separator: "\n"), verifiedClean: true, hadTransportError: true)
            } else {
                lines.append("检查结果：已彻底清理干净，可以重新安装官方原版。")
                return ADBUninstallReport(output: lines.joined(separator: "\n"), verifiedClean: true, hadTransportError: false)
            }
        } catch {
            lines.append("检查结果：结果未知（复查时连接中断：\(error.localizedDescription)，请重连车机后再次核验）")
            return ADBUninstallReport(output: lines.joined(separator: "\n"), verifiedClean: false, hadTransportError: true)
        }
    }

    /// Lists third-party apps (and uninstalled residue) for the selected Android user space.
    func listThirdPartyApps(userId: Int) async throws -> [CarInstalledApp] {
        let installedOut = try await runShell("pm list packages -3 --user \(userId) 2>&1", timeout: 15)
        let allOut = (try? await runShell("pm list packages -3 -u --user \(userId) 2>&1", timeout: 15)) ?? installedOut
        return CarAppParser.mergeThirdPartyPackages(
            installedOutput: installedOut,
            includingUninstalledOutput: allOut
        )
    }

    /// Inspects installed versions, overlay permissions, and HUD accessibility status for the selected user space.
    func inspectMaintenanceStatus(userId: Int) async throws -> CarMaintenanceStatus {
        let lbPath = (try? await runShell("pm path --user \(userId) uk.xuewan.lightbox 2>&1", timeout: 10)) ?? ""
        let rearPath = (try? await runShell("pm path --user \(userId) uk.xuewan.lightbox.rear 2>&1", timeout: 10)) ?? ""
        let wallPath = (try? await runShell("pm path --user \(userId) uk.xuewan.lightbox.wallpaper 2>&1", timeout: 10)) ?? ""

        let lbInstalled = lbPath.contains("package:")
        let rearInstalled = rearPath.contains("package:")
        let wallInstalled = wallPath.contains("package:")

        let lbDump = lbInstalled ? ((try? await runShell("dumpsys package uk.xuewan.lightbox 2>&1", timeout: 15)) ?? "") : ""
        let rearDump = rearInstalled ? ((try? await runShell("dumpsys package uk.xuewan.lightbox.rear 2>&1", timeout: 12)) ?? "") : ""
        let wallDump = wallInstalled ? ((try? await runShell("dumpsys package uk.xuewan.lightbox.wallpaper 2>&1", timeout: 12)) ?? "") : ""

        let lbVersion = CarAppParser.parseDumpsysVersion(lbDump)
        let rearVersion = CarAppParser.parseDumpsysVersion(rearDump)
        let wallVersion = CarAppParser.parseDumpsysVersion(wallDump)

        let lbOp = lbInstalled ? ((try? await runShell("appops get --user \(userId) uk.xuewan.lightbox SYSTEM_ALERT_WINDOW 2>&1", timeout: 10)) ?? "") : ""
        let rearOp = rearInstalled ? ((try? await runShell("appops get --user \(userId) uk.xuewan.lightbox.rear SYSTEM_ALERT_WINDOW 2>&1", timeout: 10)) ?? "") : ""

        let enabledA11yRaw = (try? await runShell("settings --user \(userId) get secure enabled_accessibility_services 2>&1", timeout: 10)) ?? ""
        let masterA11yRaw = (try? await runShell("settings --user \(userId) get secure accessibility_enabled 2>&1", timeout: 10)) ?? ""
        let enabledServices = CarAppParser.parseEnabledAccessibilityServices(enabledA11yRaw)
        let masterEnabled = masterA11yRaw.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
        let hudDeclared = lbDump.contains(CarMaintenanceStatus.hudServiceComponent)
            && lbDump.contains("BIND_ACCESSIBILITY_SERVICE")
        let hudEnabled = masterEnabled && enabledServices.contains(CarMaintenanceStatus.hudServiceComponent)

        return CarMaintenanceStatus(
            userId: userId,
            lightboxInstalled: lbInstalled,
            lightboxVersionName: lbVersion.versionName,
            lightboxVersionCode: lbVersion.versionCode,
            rearInstalled: rearInstalled,
            rearVersionName: rearVersion.versionName,
            wallpaperInstalled: wallInstalled,
            wallpaperVersionName: wallVersion.versionName,
            lightboxOverlayAllowed: CarAppParser.parseAppOpsAllowed(lbOp),
            rearOverlayAllowed: CarAppParser.parseAppOpsAllowed(rearOp),
            hudAccessibilityDeclared: hudDeclared,
            hudAccessibilityEnabled: hudEnabled,
            accessibilityMasterEnabled: masterEnabled,
            enabledAccessibilityServices: enabledServices
        )
    }

    /// Re-applies SYSTEM_ALERT_WINDOW and starts verified Lightbox foreground services for center or rear screen.
    func repairLightboxPermissionsAndServices(userId: Int) async -> String {
        var lines: [String] = []
        let mainPath = (try? await runShell("pm path --user \(userId) uk.xuewan.lightbox 2>&1", timeout: 10)) ?? ""
        if mainPath.contains("package:") {
            lines.append(await configureLightboxPostInstall(userId: userId))
        }
        let rearPath = (try? await runShell("pm path --user \(userId) uk.xuewan.lightbox.rear 2>&1", timeout: 10)) ?? ""
        if rearPath.contains("package:") {
            _ = try? await runShell("appops set --user \(userId) uk.xuewan.lightbox.rear SYSTEM_ALERT_WINDOW allow 2>&1", timeout: 10)
            let rearOp = (try? await runShell("appops get --user \(userId) uk.xuewan.lightbox.rear SYSTEM_ALERT_WINDOW 2>&1", timeout: 10)) ?? ""
            if CarAppParser.parseAppOpsAllowed(rearOp) {
                lines.append("吸顶屏悬浮按钮权限 SYSTEM_ALERT_WINDOW：已开启")
                _ = try? await runShell("am start-foreground-service --user \(userId) -n uk.xuewan.lightbox.rear/uk.xuewan.lightbox.rear.FloatButtonService 2>&1", timeout: 10)
                lines.append("已发送后排悬浮按钮服务拉起指令")
            } else {
                lines.append("吸顶屏悬浮按钮权限未确认开启")
            }
        }
        if lines.isEmpty {
            return "user \(userId) 中未检测到 LIGHTBOX 主程序或吸顶屏程序。"
        }
        return lines.joined(separator: "\n")
    }

    /// Safely enables LIGHTBOX HUD accessibility service additively, preserving all existing accessibility services.
    func enableHudAccessibilityAdditively(userId: Int) async throws -> String {
        guard (0...99).contains(userId) else {
            throw ADBClientError.protocolError("仅支持对中控/副驾用户空间（0~99）配置 HUD 无障碍。")
        }
        let status = try await inspectMaintenanceStatus(userId: userId)
        guard status.lightboxInstalled else {
            throw ADBClientError.protocolError("user \(userId) 未安装 LIGHTBOX MAX。")
        }
        guard status.hudAccessibilityDeclared else {
            throw ADBClientError.protocolError("当前已安装的 LIGHTBOX 版本未声明 HudNotificationService 无障碍组件。")
        }

        let target = CarMaintenanceStatus.hudServiceComponent
        let merged = CarAppParser.buildAdditiveAccessibilityServices(
            existing: status.enabledAccessibilityServices,
            adding: target
        )
        let escapedMerged = merged.replacingOccurrences(of: "'", with: "'\\''")
        _ = try await runShell("settings --user \(userId) put secure enabled_accessibility_services '\(escapedMerged)' 2>&1", timeout: 10)
        _ = try await runShell("settings --user \(userId) put secure accessibility_enabled 1 2>&1", timeout: 10)

        let verifyRaw = try await runShell("settings --user \(userId) get secure enabled_accessibility_services 2>&1", timeout: 10)
        let verifyMaster = (try await runShell("settings --user \(userId) get secure accessibility_enabled 2>&1", timeout: 10))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let verifiedList = CarAppParser.parseEnabledAccessibilityServices(verifyRaw)
        let preservedAll = status.enabledAccessibilityServices.allSatisfy { verifiedList.contains($0) }
        guard preservedAll, verifiedList.contains(target), verifyMaster == "1" else {
            throw ADBClientError.protocolError("HUD 无障碍回读校验未通过，请前往车机系统设置手动检查。")
        }
        return "已安全开启 HUD 通知无障碍（保留原有 \(status.enabledAccessibilityServices.count) 项服务）。"
    }

    /// Safely uninstalls a verified third-party package from the selected user space (never touches system apps).
    func uninstallThirdPartyPackage(_ packageName: String, userId: Int) async throws -> String {
        guard CarAppParser.isSafePackageName(packageName) else {
            throw ADBClientError.protocolError("包名格式无效：\(packageName)")
        }
        let thirdPartyList = try await runShell("pm list packages -3 -u --user \(userId) 2>&1", timeout: 10)
        let validThirdParty = Set(CarAppParser.parsePackageList(thirdPartyList))
        guard validThirdParty.contains(packageName) else {
            throw ADBClientError.protocolError("仅允许卸载第三方应用，系统应用受保护不可操作。")
        }
        let out = try await runShell("pm uninstall --user \(userId) \(packageName) 2>&1", timeout: 30)
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Safely clears app data for a verified third-party package in the selected user space (never touches system apps).
    func clearThirdPartyPackageData(_ packageName: String, userId: Int) async throws -> String {
        guard CarAppParser.isSafePackageName(packageName) else {
            throw ADBClientError.protocolError("包名格式无效：\(packageName)")
        }
        let thirdPartyList = try await runShell("pm list packages -3 -u --user \(userId) 2>&1", timeout: 10)
        let validThirdParty = Set(CarAppParser.parsePackageList(thirdPartyList))
        guard validThirdParty.contains(packageName) else {
            throw ADBClientError.protocolError("仅允许清理第三方应用数据，系统应用受保护不可操作。")
        }
        let out = try await runShell("pm clear --user \(userId) \(packageName) 2>&1", timeout: 20)
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func configureLightboxRearPostInstall(userId: Int) async -> String {
        var lines: [String] = []
        let pkg = OfficialCarPackageKind.lightboxRear.expectedPackageName
        let pathOut = (try? await runShell("pm path --user \(userId) \(pkg) 2>&1", timeout: 10)) ?? ""
        if pathOut.contains("package:") {
            lines.append("已确认 \(pkg) 存在于 user \(userId)")
        } else {
            lines.append("提示：pm path --user \(userId) 未返回后排包路径（\(pathOut.trimmingCharacters(in: .whitespacesAndNewlines))）")
        }
        _ = try? await runShell("appops set --user \(userId) \(pkg) SYSTEM_ALERT_WINDOW allow 2>&1", timeout: 10)
        let opOut = ((try? await runShell("appops get --user \(userId) \(pkg) SYSTEM_ALERT_WINDOW 2>&1", timeout: 10)) ?? "").lowercased()
        if opOut.contains("allow") {
            lines.append("后排悬浮窗权限 SYSTEM_ALERT_WINDOW：已开启")
            _ = try? await runShell("am start-foreground-service --user \(userId) -n \(pkg)/.FloatButtonService 2>&1", timeout: 10)
            lines.append("已发送后排悬浮球后台服务拉起指令")
        } else {
            lines.append("后排悬浮窗权限未确认开启（可在后排屏幕系统设置中手动允许）")
        }
        return lines.joined(separator: "\n")
    }

    private func configureLightboxPostInstall(userId: Int) async -> String {
        var lines: [String] = []
        let pathOut = (try? await runShell("pm path --user \(userId) uk.xuewan.lightbox 2>&1", timeout: 10)) ?? ""
        if pathOut.contains("package:") {
            lines.append("已确认 uk.xuewan.lightbox 存在于 user \(userId)")
        } else {
            lines.append("警告：pm path --user \(userId) 未返回包路径（\(pathOut.trimmingCharacters(in: .whitespacesAndNewlines))）")
        }

        _ = try? await runShell("appops set --user \(userId) uk.xuewan.lightbox SYSTEM_ALERT_WINDOW allow 2>&1", timeout: 10)
        let opOut = ((try? await runShell("appops get --user \(userId) uk.xuewan.lightbox SYSTEM_ALERT_WINDOW 2>&1", timeout: 10)) ?? "").lowercased()
        if opOut.contains("allow") {
            lines.append("悬浮窗权限 SYSTEM_ALERT_WINDOW：已开启")
            for service in [
                "uk.xuewan.lightbox/com.test.aidldemo.TurnBlindOverlayService",
                "uk.xuewan.lightbox/com.test.aidldemo.FsFloatService",
                "uk.xuewan.lightbox/com.test.aidldemo.MobileV2Service",
            ] {
                _ = try? await runShell("am start-foreground-service --user \(userId) -n \(service) 2>&1", timeout: 10)
            }
            lines.append("已发送 LIGHTBOX 后台服务拉起指令")
        } else {
            lines.append("悬浮窗权限未确认开启（可在车机系统设置中手动允许）")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Sync Stream Upload

    private func pushFile(
        fileURL: URL,
        totalBytes: Int64,
        remotePath: String,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws {
        try await withStreamLock {
            let handle = try FileHandle(forReadingFrom: fileURL)
            defer { try? handle.close() }

            let localId = allocateLocalId()
            let remoteId = try await openStream(localId: localId, destination: "sync:", timeout: 10)
            var incomingBuffer = Data()

            try await sendSyncBytes(
                ADBSyncProtocol.sendHeader(remotePath: remotePath),
                localId: localId,
                remoteId: remoteId,
                incomingBuffer: &incomingBuffer
            )

            var sentBytes: Int64 = 0
            let chunkLimit = min(ADBSyncProtocol.maxDataChunkSize, max(4096, peerMaxData - 8))
            while true {
                try Task.checkCancellation()
                let nextChunk: Data? = try autoreleasepool {
                    guard let chunk = try handle.read(upToCount: chunkLimit), !chunk.isEmpty else {
                        return nil
                    }
                    return chunk
                }
                guard let chunk = nextChunk else { break }
                try await sendSyncBytes(
                    ADBSyncProtocol.dataChunk(chunk),
                    localId: localId,
                    remoteId: remoteId,
                    incomingBuffer: &incomingBuffer
                )
                sentBytes += Int64(chunk.count)
                onProgress(sentBytes, totalBytes)
            }

            let mtime = UInt32(Date().timeIntervalSince1970)
            try await sendSyncBytes(
                ADBSyncProtocol.done(mtime: mtime),
                localId: localId,
                remoteId: remoteId,
                incomingBuffer: &incomingBuffer
            )

            while true {
                let status = ADBSyncProtocol.parseStatus(incomingBuffer)
                switch status {
                case .okay:
                    try? await sendSyncBytes(
                        ADBSyncProtocol.quit(),
                        localId: localId,
                        remoteId: remoteId,
                        incomingBuffer: &incomingBuffer
                    )
                    try? await send(ADBMessage.close(localId: localId, remoteId: remoteId))
                    return
                case .fail(let reason):
                    try? await send(ADBMessage.close(localId: localId, remoteId: remoteId))
                    throw ADBClientError.syncFailed(reason)
                case .incomplete:
                    let msg = try await readMessage(timeout: 20)
                    guard msg.arg1 == localId else { continue }
                    switch msg.command {
                    case .wrte:
                        incomingBuffer.append(msg.payload)
                        try await send(ADBMessage.okay(localId: localId, remoteId: remoteId))
                    case .clse:
                        throw ADBClientError.streamClosed
                    default:
                        continue
                    }
                }
            }
        }
    }

    private func sendSyncBytes(
        _ bytes: Data,
        localId: UInt32,
        remoteId: UInt32,
        incomingBuffer: inout Data
    ) async throws {
        var offset = 0
        while offset < bytes.count {
            try Task.checkCancellation()
            let end = min(offset + peerMaxData, bytes.count)
            let slice = Data(bytes[offset..<end])
            offset = end
            try await send(ADBMessage.write(localId: localId, remoteId: remoteId, payload: slice))
            try await waitForOkay(localId: localId, remoteId: remoteId, incomingBuffer: &incomingBuffer)
        }
    }

    private func openStream(localId: UInt32, destination: String, timeout: TimeInterval) async throws -> UInt32 {
        try await send(ADBMessage.open(localId: localId, destination: destination))
        while true {
            let msg = try await readMessage(timeout: timeout)
            guard msg.arg1 == localId else { continue }
            switch msg.command {
            case .okay:
                return msg.arg0
            case .clse:
                throw ADBClientError.streamRejected(destination)
            default:
                continue
            }
        }
    }

    private func waitForOkay(localId: UInt32, remoteId: UInt32, incomingBuffer: inout Data) async throws {
        while true {
            let msg = try await readMessage(timeout: 20)
            guard msg.arg1 == localId else { continue }
            switch msg.command {
            case .okay:
                return
            case .wrte:
                incomingBuffer.append(msg.payload)
                try await send(ADBMessage.okay(localId: localId, remoteId: remoteId))
            case .clse:
                throw ADBClientError.streamClosed
            default:
                continue
            }
        }
    }

    private func allocateLocalId() -> UInt32 {
        if nextLocalId == 0 { nextLocalId = 1 }
        defer { nextLocalId &+= 1 }
        return nextLocalId
    }

    // MARK: - Low-Level NWConnection Framing

    private func waitUntilReady(timeout: TimeInterval) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var resumed = false
            let finish: (Result<Void, Error>) -> Void = { result in
                guard !resumed else { return }
                resumed = true
                continuation.resume(with: result)
            }
            connection.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.connection.stateUpdateHandler = nil
                    finish(.success(()))
                case .failed(let error):
                    self?.connection.stateUpdateHandler = nil
                    finish(.failure(error))
                case .cancelled:
                    self?.connection.stateUpdateHandler = nil
                    finish(.failure(ADBClientError.disconnected))
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                if !resumed {
                    self?.connection.stateUpdateHandler = nil
                    finish(.failure(ADBClientError.connectionTimedOut))
                }
            }
        }
    }

    private func send(_ message: ADBMessage) async throws {
        // Always include payload checksum so both 0x01000000 and 0x01000001 adbd accept outgoing frames.
        let payload = message.encode(skipChecksum: false)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [weak self] in
                guard let self, !self.closed else {
                    continuation.resume(throwing: ADBClientError.disconnected)
                    return
                }
                self.connection.send(content: payload, completion: .contentProcessed { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: ())
                    }
                })
            }
        }
    }

    private func readMessage(timeout: TimeInterval, isAuthorizationWait: Bool = false) async throws -> ADBMessage {
        let headerData = try await readExact(ADBMessage.headerSize, timeout: timeout, isAuthorizationWait: isAuthorizationWait)
        do {
            let header = try ADBMessage.Header(data: headerData)
            let payload: Data
            if header.dataLength > 0 {
                payload = try await readExact(header.dataLength, timeout: max(timeout, 15), isAuthorizationWait: false)
            } else {
                payload = Data()
            }
            return try ADBMessage.decode(header: header, payload: payload, protocolVersion: protocolVersion)
        } catch let error as ADBClientError {
            throw error
        } catch {
            // Framing/checksum failure: the byte stream can no longer be trusted.
            disconnect()
            throw error
        }
    }

    /// Must be called on `queue`. Marks the connection dead so it is never reused after a framing hazard.
    private func poisonOnQueue() {
        setAlive(false)
        guard !closed else { return }
        closed = true
        connection.stateUpdateHandler = nil
        connection.cancel()
    }

    private func readExact(_ count: Int, timeout: TimeInterval, isAuthorizationWait: Bool) async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            queue.async { [weak self] in
                guard let self, !self.closed else {
                    continuation.resume(throwing: ADBClientError.disconnected)
                    return
                }
                var resumed = false
                let finish: (Result<Data, Error>) -> Void = { result in
                    guard !resumed else { return }
                    resumed = true
                    continuation.resume(with: result)
                }

                self.queue.asyncAfter(deadline: .now() + timeout) {
                    if !resumed {
                        // A pending NWConnection.receive would later swallow bytes and desynchronize the
                        // 24-byte ADB framing, so poison this connection instead of reusing it.
                        self.poisonOnQueue()
                        finish(.failure(isAuthorizationWait ? ADBClientError.authorizationTimedOut : ADBClientError.connectionTimedOut))
                    }
                }

                func receiveNext(collected: Data) {
                    guard !resumed else { return }
                    let remaining = count - collected.count
                    if remaining == 0 {
                        finish(.success(collected))
                        return
                    }
                    self.connection.receive(minimumIncompleteLength: 1, maximumLength: remaining) { chunk, _, isComplete, error in
                        guard !resumed else { return }
                        if let error {
                            self.poisonOnQueue()
                            finish(.failure(error))
                            return
                        }
                        var next = collected
                        if let chunk { next.append(chunk) }
                        if next.count == count {
                            finish(.success(next))
                        } else if isComplete || (chunk?.isEmpty ?? true) {
                            finish(.failure(ADBClientError.disconnected))
                        } else {
                            receiveNext(collected: next)
                        }
                    }
                }

                receiveNext(collected: Data())
            }
        }
    }
}

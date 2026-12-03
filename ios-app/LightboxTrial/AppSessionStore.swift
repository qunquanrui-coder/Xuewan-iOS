import Foundation
import SwiftUI
import UIKit

@MainActor
final class AppSessionStore: ObservableObject {
    struct LogEntry: Identifiable {
        let id = UUID()
        let timestamp: String
        let message: String
        let isError: Bool
    }

    enum ConnectionState: Equatable {
        case disconnected
        case connecting(String)
        case connected(ADBDeviceInfo)
        case failed(String)
    }

    /// Sentinel `-1` means omit `--user` (install into device's default user).
    static let defaultUserSentinel = -1

    @Published var host: String {
        didSet { UserDefaults.standard.set(host, forKey: "last_adb_host") }
    }
    @Published var port: String {
        didSet { UserDefaults.standard.set(port, forKey: "last_adb_port") }
    }

    @Published var connectionState: ConnectionState = .disconnected
    @Published var discoveredTargets: [DiscoveredADBTarget] = []
    @Published var bonjourServices: [String] = []
    @Published var isScanning = false
    @Published var localWiFiIP: String?

    // Official OTA catalog & local cache state
    @Published var otaMetadata: [OfficialCarPackageKind: OTAPackageMetadata] = [:]
    @Published var cachedOfficialAPKs: [OfficialCarPackageKind: CachedOfficialAPK] = [:]
    @Published var isCheckingOTA = false
    @Published var otaError: String?
    @Published var downloadingKind: OfficialCarPackageKind?
    @Published var downloadProgress: Double = 0
    @Published var downloadStatus: String?

    // Target user-space & post-install config for Lynk & Co 900
    @Published var selectedUserId: Int = 12
    @Published var enableLightboxPostSetup: Bool = true

    // Local custom APK & active install progress
    @Published var selectedAPKURL: URL?
    @Published var apkFingerprint: LocalInspection.APKFingerprint?
    @Published var customAPKError: String?
    @Published var isImportingAPK = false
    @Published var isInstalling = false
    @Published var installProgress: Double = 0
    @Published var installStatus: String?
    @Published var installOutput: String?

    @Published var probeResult: String?
    @Published var probeFailed = false
    @Published var isProbing = false

    @Published var lastQRPayload: QRPayload?
    @Published var logs: [LogEntry] = []
    @Published var keyFingerprint: String = "首次连接车机或查看本页时自动生成"
    @Published var keyPersisted = false

    private var identity: ADBKeyStore.Identity?
    private var loadingIdentity = false
    private var activeConnection: ADBConnection?
    private var scanTask: Task<Void, Never>?
    private var connectTask: Task<Void, Never>?
    private var downloadTask: Task<Void, Never>?
    private let discovery = DeviceDiscovery()

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    init() {
        self.host = UserDefaults.standard.string(forKey: "last_adb_host") ?? ""
        self.port = UserDefaults.standard.string(forKey: "last_adb_port") ?? "5555"
        self.localWiFiIP = DeviceDiscovery.currentWiFiIPv4()
        LocalInspection.ensureDocumentsFolderVisible()
        reloadCachedOfficialAPKs()
    }

    func importCustomAPK(from url: URL) {
        customAPKError = nil
        isImportingAPK = true
        appendLog("正在导入本机 APK：\(url.lastPathComponent)…")
        Task {
            defer { isImportingAPK = false }
            do {
                let imported = try await Task.detached(priority: .userInitiated) {
                    try LocalInspection.importAndFingerprint(url)
                }.value
                self.selectedAPKURL = imported.localCopyURL
                self.apkFingerprint = imported.fingerprint
                self.installStatus = nil
                self.installOutput = nil
                self.appendLog("已导入本机 APK：\(imported.fingerprint.name)（\(imported.fingerprint.size) 字节）")
            } catch {
                self.customAPKError = error.localizedDescription
                self.appendLog("导入本机 APK 失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    var endpoint: LocalEndpoint? {
        LocalEndpoint(
            address: host.trimmingCharacters(in: .whitespacesAndNewlines),
            port: port.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    var connectedDeviceInfo: ADBDeviceInfo? {
        if case .connected(let info) = connectionState { return info }
        return nil
    }

    func appendLog(_ message: String, isError: Bool = false) {
        let entry = LogEntry(
            timestamp: Self.timeFormatter.string(from: Date()),
            message: message,
            isError: isError
        )
        logs.append(entry)
        if logs.count > 250 {
            logs.removeFirst(logs.count - 250)
        }
    }

    func clearLogs() {
        logs.removeAll()
    }

    var formattedLogs: String {
        logs.map { "[\($0.timestamp)] \($0.isError ? "ERROR " : "")\($0.message)" }.joined(separator: "\n")
    }

    // MARK: - ADB RSA Key Identity

    func ensureIdentityLoaded() {
        guard identity == nil, !loadingIdentity else { return }
        loadIdentityAsync()
    }

    func loadIdentityAsync() {
        guard !loadingIdentity else { return }
        loadingIdentity = true
        keyFingerprint = "正在生成或读取 RSA-2048 密钥…"
        Task {
            defer { loadingIdentity = false }
            do {
                let loaded = try await Task.detached(priority: .utility) {
                    try ADBKeyStore.loadOrCreateIdentity()
                }.value
                self.identity = loaded
                self.keyFingerprint = loaded.colonFingerprint
                self.keyPersisted = loaded.persistedInKeychain
                appendLog("已加载 ADB RSA-2048 密钥（\(loaded.persistedInKeychain ? "Keychain 持久化" : "临时会话密钥")）。")
            } catch {
                self.keyFingerprint = "生成失败：\(error.localizedDescription)"
                appendLog(error.localizedDescription, isError: true)
            }
        }
    }

    func resetIdentity() {
        do {
            let fresh = try ADBKeyStore.resetIdentity()
            self.identity = fresh
            self.keyFingerprint = fresh.colonFingerprint
            self.keyPersisted = fresh.persistedInKeychain
            appendLog("已重新生成新的 ADB RSA-2048 密钥，下次连接车机需重新确认授权。")
        } catch {
            appendLog(error.localizedDescription, isError: true)
        }
    }

    // MARK: - Official OTA Catalog & Caching

    func reloadCachedOfficialAPKs() {
        var found: [OfficialCarPackageKind: CachedOfficialAPK] = [:]
        for kind in OfficialCarPackageKind.allCases {
            if let cached = OfficialOTAClient.findCached(kind: kind) {
                found[kind] = cached
            }
        }
        cachedOfficialAPKs = found
    }

    func refreshOfficialCatalog() {
        guard !isCheckingOTA else { return }
        isCheckingOTA = true
        otaError = nil
        appendLog("正在向 api.xuewan.uk 查询官方车机安装包最新版本…")

        Task {
            defer { isCheckingOTA = false }
            var fetchedCount = 0
            var lastError: String?
            for kind in OfficialCarPackageKind.allCases {
                do {
                    let meta = try await OfficialOTAClient.fetchMetadata(for: kind)
                    otaMetadata[kind] = meta
                    fetchedCount += 1
                    appendLog("获取到 \(kind.title) v\(meta.versionName) (build \(meta.versionCode))，\(ByteCountFormatter.string(fromByteCount: meta.size, countStyle: .file))")
                } catch {
                    lastError = error.localizedDescription
                    appendLog("查询 \(kind.title) 失败：\(error.localizedDescription)", isError: true)
                }
            }
            if fetchedCount == 0, let lastError {
                otaError = lastError
            }
            reloadCachedOfficialAPKs()
        }
    }

    func downloadOfficialPackage(_ kind: OfficialCarPackageKind) {
        guard downloadingKind == nil else { return }
        downloadingKind = kind
        downloadProgress = 0
        downloadStatus = "正在获取 \(kind.title) 官方下载地址…"
        otaError = nil
        UIApplication.shared.isIdleTimerDisabled = true
        appendLog("开始下载官方包：\(kind.title)")

        downloadTask = Task {
            defer {
                downloadingKind = nil
                downloadTask = nil
                if !isInstalling {
                    UIApplication.shared.isIdleTimerDisabled = false
                }
            }
            do {
                let meta = try await OfficialOTAClient.fetchMetadata(for: kind)
                otaMetadata[kind] = meta
                downloadStatus = "正在下载 v\(meta.versionName)（\(ByteCountFormatter.string(fromByteCount: meta.size, countStyle: .file))）…"
                let cached = try await OfficialOTAClient.downloadAndVerify(metadata: meta) { [weak self] written, total in
                    Task { @MainActor in
                        guard let self, total > 0 else { return }
                        self.downloadProgress = Double(written) / Double(total)
                        self.downloadStatus = String(
                            format: "正在下载 %@：%.1f%%（%@ / %@）",
                            kind.rawValue,
                            self.downloadProgress * 100,
                            ByteCountFormatter.string(fromByteCount: written, countStyle: .file),
                            ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
                        )
                    }
                }
                cachedOfficialAPKs[kind] = cached
                downloadProgress = 1.0
                downloadStatus = "\(kind.title) v\(cached.versionName) 已下载并通过 SHA-256 校验，可离线推送安装。"
                appendLog("官方包校验通过：\(kind.title) v\(cached.versionName) SHA-256 \(cached.sha256.prefix(12))…")
            } catch is CancellationError {
                downloadStatus = "已取消下载。"
                appendLog("已取消下载 \(kind.title)。")
            } catch {
                otaError = error.localizedDescription
                downloadStatus = "下载失败：\(error.localizedDescription)"
                appendLog("下载 \(kind.title) 失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func cancelDownload() {
        downloadTask?.cancel()
    }

    func deleteCachedOfficialPackage(_ kind: OfficialCarPackageKind) {
        OfficialOTAClient.deleteCached(kind: kind)
        cachedOfficialAPKs.removeValue(forKey: kind)
        appendLog("已清理本地缓存：\(kind.title)")
    }

    // MARK: - Discovery & ADB Connection

    func refreshNetworkInfo() {
        localWiFiIP = DeviceDiscovery.currentWiFiIPv4()
    }

    func startDiscovery(fullSubnet: Bool) {
        scanTask?.cancel()
        discoveredTargets.removeAll()
        bonjourServices.removeAll()
        refreshNetworkInfo()
        isScanning = true
        appendLog(fullSubnet ? "开始扫描当前局域网 5555 端口与 Bonjour 服务…" : "开始快速探测热点网关 5555 端口与 Bonjour 服务…")

        discovery.startBonjour { [weak self] name, type in
            Task { @MainActor in
                guard let self else { return }
                let label = "\(name) (\(type))"
                if !self.bonjourServices.contains(label) {
                    self.bonjourServices.append(label)
                    self.appendLog("Bonjour 发现服务：\(label)")
                }
            }
        }

        scanTask = Task {
            await DeviceDiscovery.scanPort5555(fullSubnet: fullSubnet) { [weak self] target in
                Task { @MainActor in
                    guard let self else { return }
                    if !self.discoveredTargets.contains(where: { $0.id == target.id }) {
                        self.discoveredTargets.append(target)
                        self.appendLog("发现开放 ADB 5555 端口的主机：\(target.host)（\(target.name)）")
                    }
                }
            }
            discovery.stopBonjour()
            isScanning = false
            appendLog("扫描结束，共找到 \(discoveredTargets.count) 台开放 5555 端口的设备。")
        }
    }

    func stopDiscovery() {
        scanTask?.cancel()
        discovery.stopBonjour()
        isScanning = false
    }

    func selectTarget(_ target: DiscoveredADBTarget) {
        host = target.host
        port = String(target.port)
        appendLog("已选中目标 \(target.host):\(target.port)")
    }

    func runReadOnlyProbe() {
        guard let endpoint, !isProbing else { return }
        isProbing = true
        probeResult = nil
        probeFailed = false
        appendLog("开始只读首包探测：\(endpoint.host):\(endpoint.port)")

        Task {
            defer { isProbing = false }
            do {
                let reply = try await ProbeClient.run(endpoint)
                switch reply {
                case .connected(let version):
                    probeResult = String(format: "收到 ADB CNXN，版本 0x%08x（免认证或已授权）。", version)
                case .authorizationRequired:
                    probeResult = "对端要求 ADB 认证（AUTH TOKEN）。可点击“连接并认证车机”继续。"
                case .tlsRequired:
                    probeResult = "对端要求升级到 TLS（STLS），需 Android 无线调试配对。"
                }
                if let probeResult { appendLog(probeResult) }
            } catch {
                probeFailed = true
                probeResult = error.localizedDescription
                appendLog("只读探测失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func connectAuthenticated() {
        guard let endpoint else { return }
        disconnect()
        connectionState = .connecting("正在准备 ADB 密钥并连接 \(endpoint.host):\(endpoint.port)…")
        appendLog("发起完整 ADB 认证连接：\(endpoint.host):\(endpoint.port)")

        connectTask = Task {
            do {
                let activeIdentity: ADBKeyStore.Identity
                if let existing = self.identity {
                    activeIdentity = existing
                } else {
                    let created = try await Task.detached(priority: .userInitiated) {
                        try ADBKeyStore.loadOrCreateIdentity()
                    }.value
                    self.identity = created
                    self.keyFingerprint = created.colonFingerprint
                    self.keyPersisted = created.persistedInKeychain
                    activeIdentity = created
                }
                let session = try await ADBConnection.connect(to: endpoint, identity: activeIdentity) { [weak self] status in
                    Task { @MainActor in
                        guard let self else { return }
                        self.connectionState = .connecting(status)
                        self.appendLog(status)
                    }
                }
                self.activeConnection = session
                self.connectionState = .connecting("已认证，正在读取设备信息与用户空间…")
                let info = try await session.fetchDeviceInfo()
                self.connectionState = .connected(info)

                // Auto-select detected user space: prefer 12 (center screen), else 100 (rear), else default.
                if info.users.contains(where: { $0.id == 12 }) {
                    self.selectedUserId = 12
                } else if info.users.contains(where: { $0.id == 100 }) {
                    self.selectedUserId = 100
                } else {
                    self.selectedUserId = Self.defaultUserSentinel
                }
                let userSummary = info.users.isEmpty ? "未返回多用户" : info.users.map { "user \($0.id)" }.joined(separator: ", ")
                self.appendLog("设备已就绪：\(info.manufacturer) \(info.model)（Android \(info.androidVersion) | \(userSummary)）")
            } catch is CancellationError {
                self.connectionState = .disconnected
                self.appendLog("已取消连接。")
            } catch {
                self.connectionState = .failed(error.localizedDescription)
                self.appendLog("连接失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func disconnect() {
        connectTask?.cancel()
        connectTask = nil
        activeConnection?.disconnect()
        activeConnection = nil
        if case .disconnected = connectionState { return }
        connectionState = .disconnected
        appendLog("已断开 ADB 连接。")
    }

    // MARK: - APK Installation

    func installOfficialPackage(_ kind: OfficialCarPackageKind) {
        guard let cached = cachedOfficialAPKs[kind] else { return }
        let userId: Int?
        if selectedUserId == Self.defaultUserSentinel {
            userId = nil
        } else {
            userId = selectedUserId
        }
        let runPostSetup = (kind == .lightboxMax && enableLightboxPostSetup)
        runInstall(
            fileURL: cached.fileURL,
            remoteFileName: "\(kind.rawValue)-\(cached.versionName).apk",
            displayName: "\(kind.title) v\(cached.versionName)",
            targetUserId: userId,
            configureLightboxMax: runPostSetup
        )
    }

    func installSelectedAPK() {
        guard let url = selectedAPKURL else { return }
        let userId = selectedUserId == Self.defaultUserSentinel ? nil : selectedUserId
        runInstall(
            fileURL: url,
            remoteFileName: url.lastPathComponent,
            displayName: url.lastPathComponent,
            targetUserId: userId,
            configureLightboxMax: false
        )
    }

    func uninstallOfficialPackage(_ kind: OfficialCarPackageKind) {
        guard !isInstalling else { return }
        guard activeConnection != nil || endpoint != nil else { return }
        isInstalling = true
        installProgress = 0
        installOutput = nil
        installStatus = "正在彻底卸载 \(kind.expectedPackageName) 及多空间残留…"
        appendLog("开始彻底卸载 \(kind.expectedPackageName)（含全部用户空间与全局残留）…")

        Task {
            defer { isInstalling = false }
            do {
                let connection = try await ensureActiveConnection()
                let knownUsers = connectedDeviceInfo?.users ?? []
                let output = try await connection.uninstallPackageCompletely(
                    packageName: kind.expectedPackageName,
                    knownUsers: knownUsers
                )
                self.installOutput = output
                self.installStatus = "卸载与残留清理已执行，请查看下方回执。"
                self.appendLog("卸载回执：\n\(output)")
                if let refreshed = try? await connection.fetchDeviceInfo() {
                    self.connectionState = .connected(refreshed)
                }
            } catch {
                self.installStatus = "卸载失败：\(error.localizedDescription)"
                self.installOutput = error.localizedDescription
                self.appendLog("卸载失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func ensureActiveConnection() async throws -> ADBConnection {
        if let existing = activeConnection, existing.isAlive {
            return existing
        }
        guard let endpoint else {
            throw ADBClientError.invalidEndpoint
        }
        let activeIdentity: ADBKeyStore.Identity
        if let existing = self.identity {
            activeIdentity = existing
        } else {
            let created = try await Task.detached(priority: .userInitiated) {
                try ADBKeyStore.loadOrCreateIdentity()
            }.value
            self.identity = created
            self.keyFingerprint = created.colonFingerprint
            self.keyPersisted = created.persistedInKeychain
            activeIdentity = created
        }
        activeConnection?.disconnect()
        activeConnection = nil
        appendLog("检测到原有 ADB 连接已断开，正在自动重连 \(endpoint.host):\(endpoint.port)…")
        let fresh = try await ADBConnection.connect(to: endpoint, identity: activeIdentity) { [weak self] status in
            Task { @MainActor in
                self?.installStatus = status
                self?.appendLog(status)
            }
        }
        self.activeConnection = fresh
        return fresh
    }

    private func isRecoverableSocketError(_ error: Error) -> Bool {
        if let adbError = error as? ADBClientError {
            switch adbError {
            case .disconnected, .streamClosed, .connectionTimedOut:
                return true
            default:
                return false
            }
        }
        let desc = error.localizedDescription.lowercased()
        return desc.contains("not connected")
            || desc.contains("broken pipe")
            || desc.contains("reset by peer")
            || desc.contains("nwerror")
            || desc.contains("57")
    }

    private func runInstall(
        fileURL: URL,
        remoteFileName: String,
        displayName: String,
        targetUserId: Int?,
        configureLightboxMax: Bool
    ) {
        guard !isInstalling else { return }
        guard activeConnection != nil || endpoint != nil else { return }
        isInstalling = true
        installProgress = 0
        installOutput = nil
        UIApplication.shared.isIdleTimerDisabled = true
        let targetDesc = targetUserId.map { "user \($0)" } ?? "默认空间"
        installStatus = "准备向 \(targetDesc) 推送 \(displayName)…"
        appendLog("开始向 \(targetDesc) 安装：\(displayName)")

        Task {
            defer {
                isInstalling = false
                if downloadingKind == nil {
                    UIApplication.shared.isIdleTimerDisabled = false
                }
            }
            do {
                var attempt = 0
                var output = ""
                while true {
                    attempt += 1
                    let connection = try await ensureActiveConnection()
                    do {
                        output = try await connection.pushAndInstallAPK(
                            from: fileURL,
                            remoteFileName: remoteFileName,
                            targetUserId: targetUserId,
                            configureLightboxMax: configureLightboxMax,
                            onStatus: { [weak self] status in
                                Task { @MainActor in
                                    self?.installStatus = status
                                    self?.appendLog(status)
                                }
                            },
                            onProgress: { [weak self] sent, total in
                                Task { @MainActor in
                                    guard let self, total > 0 else { return }
                                    self.installProgress = Double(sent) / Double(total)
                                    self.installStatus = String(
                                        format: "正在上传：%.1f%%（%@ / %@）",
                                        self.installProgress * 100,
                                        ByteCountFormatter.string(fromByteCount: sent, countStyle: .file),
                                        ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
                                    )
                                }
                            }
                        )
                        break
                    } catch {
                        if attempt == 1 && isRecoverableSocketError(error) {
                            appendLog("连接中断（\(error.localizedDescription)），正在自动重连车机并重试上传…", isError: true)
                            activeConnection?.disconnect()
                            activeConnection = nil
                            installProgress = 0
                            continue
                        }
                        throw error
                    }
                }
                self.installProgress = 1.0
                self.installOutput = output.isEmpty ? "安装命令已返回（无输出）。" : output
                let succeeded = output.localizedCaseInsensitiveContains("Success")
                self.installStatus = succeeded ? "\(displayName) 安装完成。" : "安装命令已返回，请查看结果详情。"
                self.appendLog("pm install 输出：\(self.installOutput ?? "")", isError: !succeeded)
            } catch {
                self.installStatus = "安装失败：\(error.localizedDescription)"
                self.installOutput = error.localizedDescription
                self.appendLog("APK 安装失败：\(error.localizedDescription)", isError: true)
            }
        }
    }
}

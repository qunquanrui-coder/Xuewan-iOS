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
        didSet {
            UserDefaults.standard.set(host, forKey: "last_adb_host")
            if oldValue != host {
                invalidateMismatchedADBConnection()
            }
        }
    }
    @Published var port: String {
        didSet {
            UserDefaults.standard.set(port, forKey: "last_adb_port")
            if oldValue != port {
                invalidateMismatchedADBConnection()
            }
        }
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
    @Published var downloadFailed = false

    // Target user-space & post-install config for Lynk & Co 900
    @Published var selectedUserId: Int = 12 {
        didSet {
            if oldValue != selectedUserId {
                carThirdPartyApps = []
                carMaintenanceStatus = nil
                let displayId = selectedUserId == Self.defaultUserSentinel ? 12 : selectedUserId
                carMaintenanceNote = "已切换至 user \(displayId)，请点击刷新读取该空间应用与权限。"
            }
        }
    }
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
    @Published var installFailed = false

    @Published var probeResult: String?
    @Published var probeFailed = false
    @Published var isProbing = false

    @Published var lastQRPayload: QRPayload?
    @Published var logs: [LogEntry] = []
    @Published var keyFingerprint: String = "首次连接车机或查看本页时自动生成"
    @Published var keyPersisted = false

    // Phase 2: Dashcam LAN downloader state
    @Published var dashcamEndpoint: DashcamLanEndpoint?
    @Published var dashcamVideos: [DashcamVideoItem] = []
    @Published var isLoadingDashcam = false
    @Published var dashcamStatus: String?
    @Published var dashcamError: String?
    @Published var dashcamDownloadingId: String?
    @Published var dashcamDownloadProgress: Double = 0
    @Published var dashcamDownloadStatus: String?
    @Published var dashcamBatchTotal: Int = 0
    @Published var dashcamBatchCompleted: Int = 0
    @Published var dashcamSavedRevision: Int = 0

    // Phase 2: Vehicle Binding & Remote Hub state
    @Published var boundVehicle: BoundVehicle?
    @Published var boundVehicles: [BoundVehicle] = []
    @Published var isSyncingVehicle = false
    @Published var vehicleBindingStatus: String?
    @Published var vehicleBindingError = false
    @Published var remoteHubTab: Int = 0
    @Published var pendingLightStudioEndpoint: LightStudioReceiveEndpoint?

    // Phase 2: Car ADB App Manager & Maintenance state
    @Published var carThirdPartyApps: [CarInstalledApp] = []
    @Published var carMaintenanceStatus: CarMaintenanceStatus?
    @Published var carMaintenanceNote: String?
    @Published var isRefreshingCarApps = false

    // Phase 3: Community Announcements & Pedestrian Dwell Alert state
    @Published var announcements: [CommunityAnnouncement] = []
    @Published var isLoadingAnnouncements = false
    @Published var announcementsError: String?
    @Published var pedestrianAlert: PedestrianAlertState?
    @Published var isLoadingPedestrianAlert = false
    @Published var pedestrianAlertMessage: String?
    @Published var pedestrianAlertIsError = false

    let vehicleControl = VehicleControlClient()
    let remoteView = RemoteViewClient()
    let lightStudio = LightStudioDraftStore()

    private var identity: ADBKeyStore.Identity?
    private var loadingIdentity = false
    private var activeConnection: ADBConnection?
    private var adbConnectAttemptId: UUID?
    private var dashcamRefreshToken: UUID?
    private var scanTask: Task<Void, Never>?
    private var connectTask: Task<Void, Never>?
    private var downloadTask: Task<Void, Never>?
    private var dashcamDownloadTask: Task<Void, Never>?
    private var shouldReconnectControlOnForeground = false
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
        self.boundVehicle = MobileSecureKeychain.shared.loadBoundVehicle()
        if let v = self.boundVehicle {
            self.boundVehicles = [v]
            self.vehicleControl.loadCachedTelemetry(for: v.bindingId)
        }
        LocalInspection.ensureDocumentsFolderVisible()
        reloadCachedOfficialAPKs()
    }

    func importCustomAPK(from url: URL) {
        Task {
            _ = try? await importCustomAPKAsync(from: url)
        }
    }

    @discardableResult
    func importCustomAPKAsync(from url: URL) async throws -> LocalInspection.APKFingerprint {
        customAPKError = nil
        selectedAPKURL = nil
        apkFingerprint = nil
        installStatus = nil
        installOutput = nil
        isImportingAPK = true
        appendLog("正在导入本机 APK：\(url.lastPathComponent)…")
        defer { isImportingAPK = false }
        do {
            let imported = try await Task.detached(priority: .userInitiated) {
                try LocalInspection.importAndFingerprint(url)
            }.value
            self.selectedAPKURL = imported.localCopyURL
            self.apkFingerprint = imported.fingerprint
            self.appendLog("已导入本机 APK：\(imported.fingerprint.name)（\(imported.fingerprint.size) 字节）")
            return imported.fingerprint
        } catch {
            self.selectedAPKURL = nil
            self.apkFingerprint = nil
            self.customAPKError = "导入失败（当前未选中待安装 APK）：\(error.localizedDescription)"
            self.appendLog("导入本机 APK 失败：\(error.localizedDescription)", isError: true)
            throw error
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
        downloadFailed = false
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
                downloadFailed = false
                downloadStatus = "\(kind.title) v\(cached.versionName) 已下载并通过 SHA-256 校验，可离线推送安装。"
                appendLog("官方包校验通过：\(kind.title) v\(cached.versionName) SHA-256 \(cached.sha256.prefix(12))…")
            } catch is CancellationError {
                downloadFailed = false
                downloadStatus = "已取消下载。"
                appendLog("已取消下载 \(kind.title)。")
            } catch {
                downloadFailed = true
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
        let attemptId = UUID()
        adbConnectAttemptId = attemptId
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
                    guard !Task.isCancelled, self.adbConnectAttemptId == attemptId, self.endpoint == endpoint else { return }
                    self.identity = created
                    self.keyFingerprint = created.colonFingerprint
                    self.keyPersisted = created.persistedInKeychain
                    activeIdentity = created
                }
                let session = try await ADBConnection.connect(to: endpoint, identity: activeIdentity) { [weak self] status in
                    Task { @MainActor in
                        guard let self, self.adbConnectAttemptId == attemptId else { return }
                        self.connectionState = .connecting(status)
                        self.appendLog(status)
                    }
                }
                guard !Task.isCancelled, self.adbConnectAttemptId == attemptId, self.endpoint == endpoint else {
                    session.disconnect()
                    return
                }
                self.activeConnection = session
                self.connectionState = .connecting("已认证，正在读取设备信息与用户空间…")
                let info = try await session.fetchDeviceInfo()
                guard !Task.isCancelled, self.adbConnectAttemptId == attemptId, self.activeConnection === session, self.endpoint == endpoint else {
                    session.disconnect()
                    return
                }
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
                guard self.adbConnectAttemptId == attemptId else { return }
                self.connectionState = .disconnected
                self.appendLog("已取消连接。")
            } catch {
                guard !Task.isCancelled, self.adbConnectAttemptId == attemptId else { return }
                self.connectionState = .failed(error.localizedDescription)
                self.appendLog("连接失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func disconnect() {
        adbConnectAttemptId = nil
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
        // Auto-align user space when switching between front (12) and rear (100) official packages,
        // avoiding rear user 100 bleeding into subsequent front installs.
        if kind == .lightboxRear && selectedUserId == 12 {
            selectedUserId = kind.defaultTargetUserId
        } else if (kind == .lightboxMax || kind == .lightboxWallpaper) && selectedUserId == 100 {
            selectedUserId = kind.defaultTargetUserId
        }
        let userId: Int? = selectedUserId == Self.defaultUserSentinel ? nil : selectedUserId
        let setupKind: OfficialCarPackageKind? = enableLightboxPostSetup ? kind : nil
        runInstall(
            fileURL: cached.fileURL,
            remoteFileName: "\(kind.rawValue)-\(cached.versionName).apk",
            displayName: "\(kind.title) v\(cached.versionName)",
            targetUserId: userId,
            postSetupPackageKind: setupKind
        )
    }

    func installSelectedAPK() {
        guard !isImportingAPK, let url = selectedAPKURL else { return }
        let userId = selectedUserId == Self.defaultUserSentinel ? nil : selectedUserId
        runInstall(
            fileURL: url,
            remoteFileName: url.lastPathComponent,
            displayName: url.lastPathComponent,
            targetUserId: userId,
            postSetupPackageKind: nil
        )
    }

    private var isADBOperationBusy: Bool {
        isInstalling || isRefreshingCarApps
    }

    private func invalidateMismatchedADBConnection() {
        if connectTask != nil {
            adbConnectAttemptId = nil
            connectTask?.cancel()
            connectTask = nil
            if case .connecting = connectionState {
                connectionState = .disconnected
            }
        }
        guard let active = activeConnection else { return }
        guard active.endpoint != endpoint else { return }
        active.disconnect()
        activeConnection = nil
        if case .connected = connectionState {
            connectionState = .disconnected
        }
        carThirdPartyApps = []
        carMaintenanceStatus = nil
        carMaintenanceNote = "目标车机地址已变更，请重新连接或点击刷新。"
    }

    func uninstallOfficialPackage(_ kind: OfficialCarPackageKind) {
        guard !isADBOperationBusy else {
            installStatus = "当前有正在执行的车机 ADB 任务，请等待完成后再卸载。"
            return
        }
        guard let targetEndpoint = endpoint ?? activeConnection?.endpoint else { return }
        isInstalling = true
        installProgress = 0
        installOutput = nil
        installStatus = "正在彻底卸载 \(kind.expectedPackageName) 及多空间残留（\(targetEndpoint.host):\(targetEndpoint.port)）…"
        appendLog("开始向 \(targetEndpoint.host):\(targetEndpoint.port) 彻底卸载 \(kind.expectedPackageName)（含全部用户空间与全局残留）…")

        Task {
            defer { isInstalling = false }
            do {
                let connection = try await ensureActiveConnection(for: targetEndpoint)
                let knownUsers = (connectedDeviceInfo?.endpoint == targetEndpoint) ? (connectedDeviceInfo?.users ?? []) : []
                let report = try await connection.uninstallPackageCompletely(
                    packageName: kind.expectedPackageName,
                    knownUsers: knownUsers
                )
                self.installOutput = report.output
                if report.verifiedClean {
                    self.installStatus = report.hadTransportError
                        ? "卸载复查确认无包记录（部分空间曾通信中断，请核对回执）。"
                        : "已彻底卸载并复查清干净，可重新推送官方原版。"
                } else {
                    self.installStatus = "卸载复查未确认（可能断线或仍有残留），请重连后核验回执。"
                }
                self.appendLog("卸载回执：\n\(report.output)", isError: !report.verifiedClean)
                if let refreshed = try? await connection.fetchDeviceInfo(),
                   self.activeConnection === connection {
                    self.connectionState = .connected(refreshed)
                }
            } catch {
                self.installStatus = "卸载失败：\(error.localizedDescription)"
                self.installOutput = error.localizedDescription
                self.appendLog("卸载失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func ensureActiveConnection(for expectedEndpoint: LocalEndpoint? = nil) async throws -> ADBConnection {
        guard let target = expectedEndpoint ?? endpoint else {
            throw ADBClientError.invalidEndpoint
        }
        if let existing = activeConnection, existing.isAlive, existing.endpoint == target {
            return existing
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
        if let stale = activeConnection {
            let reason = stale.endpoint == target ? "检测到原有 ADB 连接已断开" : "目标地址已切换（\(stale.endpoint.host) → \(target.host)）"
            stale.disconnect()
            activeConnection = nil
            carThirdPartyApps = []
            carMaintenanceStatus = nil
            appendLog("\(reason)，正在连接 \(target.host):\(target.port)…")
        } else {
            appendLog("正在建立 ADB 连接 \(target.host):\(target.port)…")
        }
        let fresh = try await ADBConnection.connect(to: target, identity: activeIdentity) { [weak self] status in
            Task { @MainActor in
                self?.installStatus = status
                self?.appendLog(status)
            }
        }
        self.activeConnection = fresh
        if let info = try? await fresh.fetchDeviceInfo(), self.activeConnection === fresh {
            self.connectionState = .connected(info)
        }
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
        postSetupPackageKind: OfficialCarPackageKind?
    ) {
        guard !isADBOperationBusy else {
            installStatus = "当前有正在执行的车机 ADB 任务，请等待完成后再安装。"
            return
        }
        guard let targetEndpoint = endpoint ?? activeConnection?.endpoint else { return }
        isInstalling = true
        installFailed = false
        installProgress = 0
        installOutput = nil
        UIApplication.shared.isIdleTimerDisabled = true
        let targetDesc = targetUserId.map { "user \($0)" } ?? "默认空间"
        installStatus = "准备向 \(targetEndpoint.host)（\(targetDesc)）推送 \(displayName)…"
        appendLog("开始向 \(targetEndpoint.host):\(targetEndpoint.port)（\(targetDesc)）安装：\(displayName)")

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
                    let connection = try await ensureActiveConnection(for: targetEndpoint)
                    do {
                        output = try await connection.pushAndInstallAPK(
                            from: fileURL,
                            remoteFileName: remoteFileName,
                            targetUserId: targetUserId,
                            postSetupPackageKind: postSetupPackageKind,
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
                self.installFailed = !succeeded
                self.installStatus = succeeded ? "\(displayName) 安装完成。" : "安装未成功，请查看下方回执详情。"
                self.appendLog("pm install 输出：\(self.installOutput ?? "")", isError: !succeeded)
            } catch {
                self.installFailed = true
                self.installStatus = "安装失败：\(error.localizedDescription)"
                self.installOutput = error.localizedDescription
                self.appendLog("APK 安装失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    // MARK: - Universal QR & Deep-Link Router

    func handleIncomingURL(_ url: URL, onNavigate: ((AppDestination) -> Void)? = nil) {
        if url.isFileURL {
            onNavigate?(.installer)
            importCustomAPK(from: url)
            return
        }
        let raw = url.absoluteString
        let scheme = url.scheme?.lowercased() ?? ""
        let host = url.host?.lowercased() ?? ""
        if scheme == "lightbox" {
            if host == "connect" {
                appendLog("通过系统深链打开车机安装页（lightbox://connect）。")
                onNavigate?(.installer)
                return
            }
        }
        handleUniversalQRCode(raw, onNavigate: onNavigate)
    }

    func handleUniversalQRCode(_ rawCode: String, onNavigate: ((AppDestination) -> Void)? = nil) {
        if let pairing = VehiclePairingTicket.parse(qrString: rawCode) {
            appendLog("识别到车机绑定二维码（v\(pairing.version)），正在确认安全绑定…")
            confirmVehiclePairing(ticket: pairing.ticket)
            onNavigate?(.dashboard)
            return
        }
        if let dashcam = DashcamLanEndpoint.parse(qrString: rawCode) {
            switchDashcamEndpoint(to: dashcam)
            dashcamStatus = "已识别记录仪地址 \(dashcam.host):\(dashcam.port)，正在读取视频列表…"
            appendLog("识别到行车记录仪二维码：\(dashcam.host):\(dashcam.port)")
            onNavigate?(.dashcam)
            refreshDashcamVideos()
            return
        }
        if let studioEndpoint = LightStudioReceiveEndpoint.parse(qrString: rawCode) {
            pendingLightStudioEndpoint = studioEndpoint
            appendLog("识别到车机灯语接收二维码：\(studioEndpoint.host):\(studioEndpoint.port)")
            onNavigate?(.lightStudio)
            return
        }
        let parsed = QRPayload.parse(rawCode)
        lastQRPayload = parsed
        appendLog("扫码识别到\(parsed.redactedLogSummary)")
        onNavigate?(.tools)
    }

    // MARK: - App Lifecycle (scenePhase)

    func handleAppBackgrounded() {
        if remoteView.isActive {
            remoteView.stop(reason: "APP_BACKGROUND", sendBye: true)
            appendLog("应用切入后台，已自动停止远程查看以节省时长并释放音频会话。")
        }
        if vehicleControl.phase.isReady || vehicleControl.phase == .waitingCar || vehicleControl.phase == .connecting {
            shouldReconnectControlOnForeground = true
            vehicleControl.disconnect(sendBye: true)
            appendLog("应用切入后台，已安全挂起车控信令通道。")
        }
    }

    func handleAppBecameActive() {
        refreshNetworkInfo()
        if shouldReconnectControlOnForeground, boundVehicle != nil, vehicleControl.phase == .idle {
            shouldReconnectControlOnForeground = false
            connectVehicleControl()
        }
    }

    // MARK: - Dashcam LAN Video Downloader

    private func switchDashcamEndpoint(to newEndpoint: DashcamLanEndpoint) {
        if dashcamEndpoint != newEndpoint {
            dashcamDownloadTask?.cancel()
            dashcamRefreshToken = nil
            dashcamVideos = []
            isLoadingDashcam = false
        }
        dashcamEndpoint = newEndpoint
        dashcamError = nil
    }

    func handleDashcamQRCode(_ rawCode: String) {
        guard let endpoint = DashcamLanEndpoint.parse(qrString: rawCode) else {
            dashcamError = "这不是行车记录仪连接二维码，请扫描车机 LIGHTBOX MAX → 手车互联 → 行车记录仪中显示的二维码。"
            dashcamStatus = dashcamError
            appendLog("记录仪扫码失败：非有效记录仪二维码。", isError: true)
            return
        }
        switchDashcamEndpoint(to: endpoint)
        dashcamStatus = "已识别车机记录仪 \(endpoint.host):\(endpoint.port)，正在读取列表…"
        appendLog("已识别行车记录仪地址：\(endpoint.host):\(endpoint.port)")
        refreshDashcamVideos()
    }

    func connectDashcamManual(_ address: String) {
        guard let endpoint = DashcamLanEndpoint.parseManual(address) else {
            dashcamError = "请输入有效的车机热点/局域网私有 IP 地址与端口（如 192.168.43.1:18080）。"
            dashcamStatus = dashcamError
            return
        }
        switchDashcamEndpoint(to: endpoint)
        dashcamStatus = "正在连接 \(endpoint.host):\(endpoint.port)…"
        appendLog("手动连接行车记录仪：\(endpoint.host):\(endpoint.port)")
        refreshDashcamVideos()
    }

    func refreshDashcamVideos() {
        guard let endpoint = dashcamEndpoint else { return }
        let token = UUID()
        dashcamRefreshToken = token
        isLoadingDashcam = true
        dashcamError = nil
        dashcamStatus = "正在从 \(endpoint.host):\(endpoint.port) 读取录像列表…"

        Task {
            defer {
                if self.dashcamRefreshToken == token {
                    self.isLoadingDashcam = false
                }
            }
            do {
                let list = try await DashcamClient.shared.fetchVideos(endpoint: endpoint)
                guard self.dashcamEndpoint == endpoint, self.dashcamRefreshToken == token else { return }
                self.dashcamVideos = list
                self.dashcamStatus = "已读取 \(list.count) 个车机录像文件。"
                self.appendLog("行车记录仪列表刷新成功：共 \(list.count) 个视频。")
            } catch {
                guard self.dashcamEndpoint == endpoint, self.dashcamRefreshToken == token else { return }
                self.dashcamError = error.localizedDescription
                self.dashcamStatus = "读取失败：\(error.localizedDescription)"
                self.appendLog("行车记录仪列表读取失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func isDashcamVideoSaved(_ video: DashcamVideoItem) -> Bool {
        _ = dashcamSavedRevision
        guard let endpoint = dashcamEndpoint else { return false }
        return DashcamClient.shared.isVideoSaved(endpoint: endpoint, video: video)
    }

    func dashcamPartialBytes(for video: DashcamVideoItem) -> Int64 {
        _ = dashcamSavedRevision
        guard let endpoint = dashcamEndpoint else { return 0 }
        return DashcamClient.shared.partialBytesDownloaded(endpoint: endpoint, video: video)
    }

    func downloadDashcamVideo(_ video: DashcamVideoItem) {
        downloadDashcamBatch([video])
    }

    func downloadDashcamBatch(_ videos: [DashcamVideoItem]) {
        guard let endpoint = dashcamEndpoint, dashcamDownloadingId == nil, !videos.isEmpty else { return }
        dashcamBatchTotal = videos.count
        dashcamBatchCompleted = 0
        dashcamError = nil
        UIApplication.shared.isIdleTimerDisabled = true
        if videos.count == 1 {
            appendLog("开始下载记录仪视频到系统相册（支持 Range 断点续传）：\(videos[0].name)")
        } else {
            appendLog("开始批量下载 \(videos.count) 个记录仪视频到系统相册（支持 Range 断点续传）…")
        }

        dashcamDownloadTask = Task {
            var succeededCount = 0
            var failedMessages: [String] = []
            defer {
                dashcamDownloadingId = nil
                dashcamDownloadTask = nil
                dashcamBatchTotal = 0
                dashcamBatchCompleted = 0
                dashcamSavedRevision += 1
                if !isInstalling && downloadingKind == nil {
                    UIApplication.shared.isIdleTimerDisabled = false
                }
            }

            for (index, video) in videos.enumerated() {
                if Task.isCancelled { break }
                dashcamDownloadingId = video.id
                dashcamDownloadProgress = 0
                let prefix = videos.count > 1 ? "[\(index + 1)/\(videos.count)] " : ""
                dashcamDownloadStatus = "\(prefix)正在连接 \(video.name)…"

                do {
                    try await DashcamClient.shared.downloadAndSaveToPhotos(endpoint: endpoint, video: video) { [weak self] written, total, resumedOffset in
                        Task { @MainActor in
                            guard let self, total > 0 else { return }
                            self.dashcamDownloadProgress = min(1.0, Double(written) / Double(total))
                            let resumeTag = resumedOffset > 0
                                ? "（续传自 \(ByteCountFormatter.string(fromByteCount: resumedOffset, countStyle: .file))）"
                                : ""
                            self.dashcamDownloadStatus = String(
                                format: "%@%@%@：%.1f%%（%@ / %@）",
                                prefix,
                                video.name,
                                resumeTag,
                                self.dashcamDownloadProgress * 100,
                                ByteCountFormatter.string(fromByteCount: written, countStyle: .file),
                                ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
                            )
                        }
                    }
                    succeededCount += 1
                    dashcamBatchCompleted = succeededCount
                    dashcamDownloadProgress = 1.0
                    dashcamSavedRevision += 1
                    appendLog("行车记录仪视频已保存到系统相册：\(video.name)")
                } catch is CancellationError {
                    if self.dashcamEndpoint == endpoint {
                        if videos.count > 1 {
                            self.dashcamStatus = "已取消批量下载（已完成 \(succeededCount)/\(videos.count) 个，未完成录像已保留断点缓存）。"
                        } else {
                            self.dashcamStatus = "已暂停下载，下次点击将自动从断点继续传输。"
                        }
                    }
                    self.appendLog("已暂停/取消下载记录仪视频（断点缓存已保留）：\(video.name)")
                    return
                } catch {
                    failedMessages.append("\(video.name)：\(error.localizedDescription)")
                    appendLog("记录仪视频保存失败（\(video.name)）：\(error.localizedDescription)", isError: true)
                    if videos.count == 1 {
                        if self.dashcamEndpoint == endpoint {
                            self.dashcamError = error.localizedDescription
                            self.dashcamStatus = "下载或保存失败：\(error.localizedDescription)"
                        }
                        return
                    }
                }
            }

            guard self.dashcamEndpoint == endpoint else { return }
            if videos.count == 1 && succeededCount == 1 {
                self.dashcamStatus = "「\(videos[0].name)」已保存到 iPhone 系统相册。"
                self.dashcamError = nil
            } else if failedMessages.isEmpty {
                self.dashcamStatus = "批量保存完成：共 \(succeededCount) 个录像已存入 iPhone 系统相册。"
                self.dashcamError = nil
            } else {
                self.dashcamError = failedMessages.first
                self.dashcamStatus = "批量下载结束：成功 \(succeededCount)/\(videos.count)，失败 \(failedMessages.count) 个（支持断点续传重试）。"
            }
        }
    }

    func cancelDashcamDownload() {
        dashcamDownloadTask?.cancel()
    }

    // MARK: - Vehicle Binding, Light Show Control & Remote View

    private func resetBoundVehicleSessions(reason: String) {
        vehicleControl.disconnect(sendBye: true)
        vehicleControl.resetSessionData()
        remoteView.stop(reason: reason, sendBye: true)
        pedestrianAlert = nil
        pedestrianAlertMessage = nil
        pedestrianAlertIsError = false
    }

    func confirmVehiclePairing(ticket: String) {
        guard !isSyncingVehicle else { return }
        isSyncingVehicle = true
        vehicleBindingError = false
        vehicleBindingStatus = "正在向 api.xuewan.uk 确认车辆安全绑定…"

        Task {
            defer { isSyncingVehicle = false }
            do {
                let previousBindingId = self.boundVehicle?.bindingId
                let bound = try await MobileAPIClient.shared.confirmPairing(ticket: ticket)
                if previousBindingId != bound.bindingId {
                    self.resetBoundVehicleSessions(reason: "REBOUND_VEHICLE")
                }
                self.boundVehicle = bound
                self.vehicleBindingError = false
                self.vehicleBindingStatus = "\(bound.vehicleName) 已绑定到本手机，正在同步版本信息…"
                self.appendLog("车辆绑定成功：\(bound.vehicleName)（\(bound.bindingId)）")
                if let synced = try? await MobileAPIClient.shared.syncBoundVehicle(bound) {
                    self.boundVehicle = synced
                    self.vehicleBindingStatus = synced.lightboxUpdateAvailable
                        ? "\(synced.vehicleName) 已绑定 · 发现车机新版本 v\(synced.lightboxLatestVersion)"
                        : "\(synced.vehicleName) 已绑定（车机 \(synced.lightboxVersion.isEmpty ? "版本已同步" : "v" + synced.lightboxVersion)）"
                } else {
                    self.vehicleBindingStatus = "\(bound.vehicleName) 已绑定到本手机。"
                }
            } catch {
                self.vehicleBindingError = true
                self.vehicleBindingStatus = "绑定失败：\(error.localizedDescription)"
                self.appendLog("车辆绑定失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func syncBoundVehicleStatus() {
        guard let current = boundVehicle, !isSyncingVehicle else { return }
        isSyncingVehicle = true
        vehicleBindingError = false
        vehicleBindingStatus = "正在同步车辆信息与车机版本…"

        Task {
            defer { isSyncingVehicle = false }
            do {
                let updated = try await MobileAPIClient.shared.syncBoundVehicle(current)
                self.boundVehicle = updated
                self.vehicleBindingError = false
                self.vehicleBindingStatus = updated.lightboxUpdateAvailable
                    ? "已同步：车机有新版本 v\(updated.lightboxLatestVersion) 可更新。"
                    : "已同步：\(updated.vehicleName) 状态正常。"
                self.appendLog("车辆状态已同步：\(updated.vehicleName)，车机版本 \(updated.lightboxVersion)")
            } catch let apiError as MobileAPIError where apiError.httpStatus == 404 {
                MobileSecureKeychain.shared.saveBoundVehicle(nil)
                self.boundVehicle = nil
                self.resetBoundVehicleSessions(reason: "UNBOUND")
                self.vehicleBindingError = true
                self.vehicleBindingStatus = "这台手机已被车机移除绑定，请重新扫码绑定。"
                self.appendLog("车辆绑定已被移除（404）。", isError: true)
            } catch {
                self.vehicleBindingError = true
                self.vehicleBindingStatus = "同步失败：\(error.localizedDescription)"
                self.appendLog("同步车辆状态失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func unbindCurrentVehicle() {
        guard let current = boundVehicle, !isSyncingVehicle else { return }
        isSyncingVehicle = true
        vehicleBindingError = false
        vehicleBindingStatus = "正在解除本机绑定…"
        resetBoundVehicleSessions(reason: "UNBIND")

        Task {
            defer { isSyncingVehicle = false }
            do {
                try await MobileAPIClient.shared.unbindVehicle(current)
                self.boundVehicle = nil
                self.vehicleBindingError = false
                self.vehicleBindingStatus = "已解除与「\(current.vehicleName)」的绑定。"
                self.appendLog("已解除车辆绑定：\(current.vehicleName)")
            } catch {
                self.vehicleBindingError = true
                self.vehicleBindingStatus = "解绑失败：\(error.localizedDescription)"
                self.appendLog("解绑失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func fetchBoundVehiclesFromCloud() {
        guard !isSyncingVehicle else { return }
        isSyncingVehicle = true
        vehicleBindingError = false
        vehicleBindingStatus = "正在从云端同步本机已绑定车辆…"

        Task {
            defer { isSyncingVehicle = false }
            do {
                let list = try await MobileAPIClient.shared.fetchBoundVehicles()
                self.boundVehicles = list
                if list.isEmpty {
                    self.vehicleBindingStatus = "云端暂无与本手机绑定的车辆，请扫描车机绑定二维码。"
                    self.appendLog("云端车辆列表为空。")
                    return
                }
                if let current = self.boundVehicle,
                   let matched = list.first(where: { $0.bindingId == current.bindingId }) {
                    self.boundVehicle = matched
                    MobileSecureKeychain.shared.saveBoundVehicle(matched)
                    self.vehicleBindingStatus = "已同步 \(list.count) 台车辆，当前：\(matched.vehicleName)。"
                } else if let first = list.first {
                    self.selectBoundVehicle(first)
                    self.vehicleBindingStatus = "已从云端恢复绑定车辆：\(first.vehicleName)（共 \(list.count) 台）。"
                }
                self.appendLog("云端车辆列表同步完成：共 \(list.count) 台。")
            } catch {
                self.vehicleBindingError = true
                self.vehicleBindingStatus = "拉取绑定车辆失败：\(error.localizedDescription)"
                self.appendLog("拉取绑定车辆失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func selectBoundVehicle(_ vehicle: BoundVehicle) {
        let previousId = boundVehicle?.bindingId
        if previousId != vehicle.bindingId {
            resetBoundVehicleSessions(reason: "SWITCH_VEHICLE")
        }
        boundVehicle = vehicle
        MobileSecureKeychain.shared.saveBoundVehicle(vehicle)
        if !boundVehicles.contains(where: { $0.bindingId == vehicle.bindingId }) {
            boundVehicles.append(vehicle)
        }
        vehicleControl.loadCachedTelemetry(for: vehicle.bindingId)
        appendLog("已切换当前车辆：\(vehicle.vehicleName)")
    }

    func connectVehicleControl() {
        guard let vehicle = boundVehicle else { return }
        vehicleControl.loadCachedTelemetry(for: vehicle.bindingId)
        vehicleControl.connect(bindingId: vehicle.bindingId) { [weak self] msg, isErr in
            self?.appendLog(msg, isError: isErr)
        }
    }

    func startRemoteView() {
        guard let vehicle = boundVehicle else { return }
        // Match Android v2.0.15: release the control WebSocket before starting remote view to avoid head-unit contention.
        if vehicleControl.phase != .idle {
            vehicleControl.disconnect(sendBye: true)
            appendLog("启动远程查看前已自动释放车控信令通道。")
        }
        remoteView.start(bindingId: vehicle.bindingId, quality: remoteView.selectedQuality) { [weak self] msg, isErr in
            self?.appendLog(msg, isError: isErr)
        }
    }

    func clearCarAppData(_ app: CarInstalledApp) {
        guard !isADBOperationBusy else {
            carMaintenanceNote = "当前有其他 ADB 任务进行中，请稍候再试。"
            return
        }
        guard let targetEndpoint = endpoint ?? activeConnection?.endpoint else { return }
        let userId = selectedUserId == Self.defaultUserSentinel ? 12 : selectedUserId
        isRefreshingCarApps = true
        carMaintenanceNote = "正在清除 user \(userId) 中 \(app.packageName) 的应用数据…"

        Task {
            defer { isRefreshingCarApps = false }
            do {
                let conn = try await ensureActiveConnection(for: targetEndpoint)
                let out = try await conn.clearThirdPartyPackageData(app.packageName, userId: userId)
                self.carMaintenanceNote = "清除数据（\(app.packageName)）：\(out.isEmpty ? "已完成" : out)"
                self.appendLog("清除数据 \(app.packageName)（user \(userId)）：\(out)")
            } catch {
                self.carMaintenanceNote = "清除数据失败：\(error.localizedDescription)"
                self.appendLog("清除数据失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    // MARK: - Car ADB App Manager & Permission Maintenance

    func refreshCarAppsAndHealth() {
        guard !isADBOperationBusy else {
            carMaintenanceNote = "当前有车机安装或卸载任务进行中，请等待完成后再刷新。"
            return
        }
        guard let targetEndpoint = endpoint ?? activeConnection?.endpoint else { return }
        let userId = selectedUserId == Self.defaultUserSentinel ? 12 : selectedUserId
        isRefreshingCarApps = true
        carMaintenanceNote = "正在读取 \(targetEndpoint.host)（user \(userId)）应用与权限状态…"
        appendLog("开始扫描车机 \(targetEndpoint.host) user \(userId) 第三方应用与权限状态…")

        Task {
            defer { isRefreshingCarApps = false }
            do {
                let conn = try await ensureActiveConnection(for: targetEndpoint)
                let apps = try await conn.listThirdPartyApps(userId: userId)
                let health = try await conn.inspectMaintenanceStatus(userId: userId)
                let currentUserId = self.selectedUserId == Self.defaultUserSentinel ? 12 : self.selectedUserId
                guard currentUserId == userId, (self.endpoint ?? conn.endpoint) == targetEndpoint else { return }
                self.carThirdPartyApps = apps
                self.carMaintenanceStatus = health
                self.carMaintenanceNote = "共检测到 \(apps.count) 个第三方应用记录（user \(userId)）。"
                self.appendLog("user \(userId) 应用体检完成：\(apps.count) 个应用，MAX 悬浮窗=\(health.lightboxOverlayAllowed)，HUD 无障碍=\(health.hudAccessibilityEnabled)。")
            } catch {
                self.carMaintenanceNote = "读取失败：\(error.localizedDescription)"
                self.appendLog("车机应用体检失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func repairCarLightboxPermissions() {
        guard !isADBOperationBusy else {
            carMaintenanceNote = "当前有其他 ADB 任务进行中，请稍候再试。"
            return
        }
        guard let targetEndpoint = endpoint ?? activeConnection?.endpoint else { return }
        let userId = selectedUserId == Self.defaultUserSentinel ? 12 : selectedUserId
        isRefreshingCarApps = true
        carMaintenanceNote = "正在修复 user \(userId) 悬浮窗权限并拉起服务…"

        Task {
            defer { isRefreshingCarApps = false }
            do {
                let conn = try await ensureActiveConnection(for: targetEndpoint)
                let summary = await conn.repairLightboxPermissionsAndServices(userId: userId)
                let health = try await conn.inspectMaintenanceStatus(userId: userId)
                let currentUserId = self.selectedUserId == Self.defaultUserSentinel ? 12 : self.selectedUserId
                guard currentUserId == userId, (self.endpoint ?? conn.endpoint) == targetEndpoint else { return }
                self.carMaintenanceStatus = health
                self.carMaintenanceNote = summary
                self.appendLog("权限修复完成：\n\(summary)")
            } catch {
                self.carMaintenanceNote = "权限修复失败：\(error.localizedDescription)"
                self.appendLog("权限修复失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func enableCarHudAccessibility() {
        guard !isADBOperationBusy else {
            carMaintenanceNote = "当前有其他 ADB 任务进行中，请稍候再试。"
            return
        }
        guard let targetEndpoint = endpoint ?? activeConnection?.endpoint else { return }
        let userId = selectedUserId == Self.defaultUserSentinel ? 12 : selectedUserId
        isRefreshingCarApps = true
        carMaintenanceNote = "正在安全增量开启 user \(userId) HUD 通知无障碍…"

        Task {
            defer { isRefreshingCarApps = false }
            do {
                let conn = try await ensureActiveConnection(for: targetEndpoint)
                let summary = try await conn.enableHudAccessibilityAdditively(userId: userId)
                let health = try await conn.inspectMaintenanceStatus(userId: userId)
                let currentUserId = self.selectedUserId == Self.defaultUserSentinel ? 12 : self.selectedUserId
                guard currentUserId == userId, (self.endpoint ?? conn.endpoint) == targetEndpoint else { return }
                self.carMaintenanceStatus = health
                self.carMaintenanceNote = summary
                self.appendLog(summary)
            } catch {
                self.carMaintenanceNote = "HUD 无障碍开启失败：\(error.localizedDescription)"
                self.appendLog("HUD 无障碍开启失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func uninstallThirdPartyApp(_ app: CarInstalledApp) {
        guard !isADBOperationBusy else {
            carMaintenanceNote = "当前有其他 ADB 任务进行中，请稍候再试。"
            return
        }
        guard let targetEndpoint = endpoint ?? activeConnection?.endpoint else { return }
        let userId = selectedUserId == Self.defaultUserSentinel ? 12 : selectedUserId
        isRefreshingCarApps = true
        carMaintenanceNote = "正在从 user \(userId) 卸载 \(app.packageName)…"

        Task {
            defer { isRefreshingCarApps = false }
            do {
                let conn = try await ensureActiveConnection(for: targetEndpoint)
                let out = try await conn.uninstallThirdPartyPackage(app.packageName, userId: userId)
                self.carMaintenanceNote = "卸载结果（\(app.packageName)）：\(out.isEmpty ? "已执行" : out)"
                self.appendLog("卸载 \(app.packageName)（user \(userId)）：\(out)")
                let apps = try await conn.listThirdPartyApps(userId: userId)
                let health = try await conn.inspectMaintenanceStatus(userId: userId)
                let currentUserId = self.selectedUserId == Self.defaultUserSentinel ? 12 : self.selectedUserId
                guard currentUserId == userId, (self.endpoint ?? conn.endpoint) == targetEndpoint else { return }
                self.carThirdPartyApps = apps
                self.carMaintenanceStatus = health
            } catch {
                self.carMaintenanceNote = "卸载失败：\(error.localizedDescription)"
                self.appendLog("卸载 \(app.packageName) 失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    // MARK: - Phase 3: Community Announcements & Pedestrian Alert

    func refreshAnnouncements() {
        guard !isLoadingAnnouncements else { return }
        isLoadingAnnouncements = true
        announcementsError = nil

        Task {
            defer { isLoadingAnnouncements = false }
            do {
                let items = try await MobileAPIClient.shared.fetchOfficialAnnouncements()
                self.announcements = items
                self.appendLog("已同步官方公告：共 \(items.count) 条。")
            } catch {
                self.announcementsError = error.localizedDescription
                self.appendLog("获取官方公告失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func refreshPedestrianAlert() {
        guard let vehicle = boundVehicle, !isLoadingPedestrianAlert else { return }
        isLoadingPedestrianAlert = true
        pedestrianAlertIsError = false
        pedestrianAlertMessage = nil

        Task {
            defer { isLoadingPedestrianAlert = false }
            do {
                let state = try await MobileAPIClient.shared.fetchPedestrianAlert(bindingId: vehicle.bindingId)
                self.pedestrianAlert = state
                self.pedestrianAlertMessage = state.allowed ? "已同步行人停留预警配置（修订 #\(state.revision)）。" : (state.statusSummary ?? "当前车辆暂未开放该内测能力。")
                self.appendLog("行人停留预警同步成功：allowed=\(state.allowed), enabled=\(state.enabled)")
            } catch {
                self.pedestrianAlertIsError = true
                self.pedestrianAlertMessage = "读取失败：\(error.localizedDescription)"
                self.appendLog("读取行人停留预警失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func savePedestrianAlert() {
        guard let vehicle = boundVehicle, let state = pedestrianAlert, !isLoadingPedestrianAlert else { return }
        isLoadingPedestrianAlert = true
        pedestrianAlertIsError = false
        let payload = state.buildSavePayload()

        Task {
            defer { isLoadingPedestrianAlert = false }
            do {
                let updated = try await MobileAPIClient.shared.updatePedestrianAlert(bindingId: vehicle.bindingId, payload: payload)
                self.pedestrianAlert = updated
                self.pedestrianAlertMessage = "行人停留预警设置已保存（修订 #\(updated.revision)）。"
                self.appendLog("行人停留预警已保存：enabled=\(updated.enabled)")
            } catch {
                self.pedestrianAlertIsError = true
                self.pedestrianAlertMessage = "保存失败：\(error.localizedDescription)"
                self.appendLog("保存行人停留预警失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func pausePedestrianAlert(minutes: Int) {
        guard let vehicle = boundVehicle, let state = pedestrianAlert, !isLoadingPedestrianAlert else { return }
        isLoadingPedestrianAlert = true
        pedestrianAlertIsError = false
        let payload = state.buildPausePayload(minutes: minutes)

        Task {
            defer { isLoadingPedestrianAlert = false }
            do {
                let updated = try await MobileAPIClient.shared.updatePedestrianAlert(bindingId: vehicle.bindingId, payload: payload)
                self.pedestrianAlert = updated
                self.pedestrianAlertMessage = minutes > 0 ? "已暂停行人停留提醒 \(minutes) 分钟。" : "已恢复行人停留提醒。"
                self.appendLog(self.pedestrianAlertMessage ?? "")
            } catch {
                self.pedestrianAlertIsError = true
                self.pedestrianAlertMessage = "操作失败：\(error.localizedDescription)"
                self.appendLog("行人预警暂停/恢复失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func ackPedestrianIncident() {
        guard let vehicle = boundVehicle, let state = pedestrianAlert, let payload = state.buildAckPayload(), !isLoadingPedestrianAlert else { return }
        isLoadingPedestrianAlert = true
        pedestrianAlertIsError = false

        Task {
            defer { isLoadingPedestrianAlert = false }
            do {
                let updated = try await MobileAPIClient.shared.updatePedestrianAlert(bindingId: vehicle.bindingId, payload: payload)
                self.pedestrianAlert = updated
                self.pedestrianAlertMessage = "已确认并忽略当前停留事件。"
                self.appendLog("已确认行人停留事件。")
            } catch {
                self.pedestrianAlertIsError = true
                self.pedestrianAlertMessage = "确认失败：\(error.localizedDescription)"
                self.appendLog("确认行人停留事件失败：\(error.localizedDescription)", isError: true)
            }
        }
    }
}

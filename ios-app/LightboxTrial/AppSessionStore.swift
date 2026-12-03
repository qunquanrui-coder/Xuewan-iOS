import Foundation
import SwiftUI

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

    @Published var selectedAPKURL: URL?
    @Published var apkFingerprint: LocalInspection.APKFingerprint?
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
    }

    var endpoint: LocalEndpoint? {
        LocalEndpoint(
            address: host.trimmingCharacters(in: .whitespacesAndNewlines),
            port: port.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    func appendLog(_ message: String, isError: Bool = false) {
        let entry = LogEntry(
            timestamp: Self.timeFormatter.string(from: Date()),
            message: message,
            isError: isError
        )
        logs.append(entry)
        if logs.count > 200 {
            logs.removeFirst(logs.count - 200)
        }
    }

    func clearLogs() {
        logs.removeAll()
    }

    var formattedLogs: String {
        logs.map { "[\($0.timestamp)] \($0.isError ? "ERROR " : "")\($0.message)" }.joined(separator: "\n")
    }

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
                self.connectionState = .connecting("已认证，正在读取设备信息…")
                let info = try await session.fetchDeviceInfo()
                self.connectionState = .connected(info)
                self.appendLog("设备已就绪：\(info.manufacturer) \(info.model)（Android \(info.androidVersion)）")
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

    func installSelectedAPK() {
        guard let connection = activeConnection, let url = selectedAPKURL, !isInstalling else { return }
        isInstalling = true
        installProgress = 0
        installOutput = nil
        installStatus = "准备上传 \(url.lastPathComponent)…"
        appendLog("开始向车机安装 APK：\(url.lastPathComponent)")

        Task {
            defer { isInstalling = false }
            do {
                let output = try await connection.pushAndInstallAPK(
                    from: url,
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
                self.installProgress = 1.0
                self.installOutput = output.isEmpty ? "安装命令已返回（无输出）。" : output
                let succeeded = output.localizedCaseInsensitiveContains("Success")
                self.installStatus = succeeded ? "APK 安装成功。" : "安装命令已返回，请查看结果详情。"
                self.appendLog("pm install 输出：\(self.installOutput ?? "")", isError: !succeeded)
            } catch {
                self.installStatus = "安装失败：\(error.localizedDescription)"
                self.installOutput = error.localizedDescription
                self.appendLog("APK 安装失败：\(error.localizedDescription)", isError: true)
            }
        }
    }
}

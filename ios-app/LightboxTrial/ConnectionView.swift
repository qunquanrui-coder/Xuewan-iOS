import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct ConnectionView: View {
    @ObservedObject var store: AppSessionStore
    @FocusState private var editing: Field?
    @State private var pickingAPK = false
    @State private var documentsFiles: [URL] = []
    @State private var pendingUninstallKind: OfficialCarPackageKind?

    private enum Field { case host, port }

    private var isConnected: Bool {
        store.connectedDeviceInfo != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                officialOTASection
                discoverySection
                endpointSection
                statusSection
                if let info = store.connectedDeviceInfo {
                    deviceInfoSection(info)
                    Section("多屏应用与权限维护") {
                        NavigationLink {
                            CarAppsView(store: store)
                        } label: {
                            Label("进入车机应用管理与权限体检", systemImage: "square.grid.2x2.fill")
                        }
                    }
                }
                localAPKSection
            }
            .navigationTitle("车机连接与安装")
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { editing = nil }
                }
            }
            .sheet(isPresented: $pickingAPK) {
                DocumentAPKPicker(
                    onPick: { url in
                        pickingAPK = false
                        store.importCustomAPK(from: url)
                    },
                    onCancel: {
                        pickingAPK = false
                    }
                )
            }
            .onAppear {
                store.refreshNetworkInfo()
                store.reloadCachedOfficialAPKs()
                documentsFiles = LocalInspection.listDocumentsFiles()
            }
            .confirmationDialog(
                "彻底卸载并清理多空间残留？",
                isPresented: Binding(
                    get: { pendingUninstallKind != nil },
                    set: { if !$0 { pendingUninstallKind = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let kind = pendingUninstallKind {
                    Button("彻底卸载 \(kind.expectedPackageName)", role: .destructive) {
                        pendingUninstallKind = nil
                        store.uninstallOfficialPackage(kind)
                    }
                }
                Button("取消", role: .cancel) { pendingUninstallKind = nil }
            } message: {
                Text("将从所有车机用户空间（user 0 / 12 / 13 / 100）及全局包记录中卸载该应用，解决签名不一致（INSTALL_FAILED_UPDATE_INCOMPATIBLE）问题。")
            }
        }
    }

    // MARK: - Official OTA Section

    private var officialOTASection: some View {
        Section {
            if store.isCheckingOTA {
                HStack {
                    ProgressView()
                    Text("正在查询官方最新版本…")
                }
            } else {
                Button {
                    store.refreshOfficialCatalog()
                } label: {
                    Label("检查官方最新车机包（api.xuewan.uk）", systemImage: "arrow.clockwise.icloud")
                }
                .disabled(store.downloadingKind != nil)
            }

            targetUserPicker

            Toggle("安装 MAX / 后排控车后自动补开悬浮窗权限并拉起服务", isOn: $store.enableLightboxPostSetup)
                .font(.subheadline)

            ForEach(OfficialCarPackageKind.allCases) { kind in
                officialPackageRow(kind)
            }

            if let downloading = store.downloadingKind {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: store.downloadProgress)
                    HStack {
                        Text(store.downloadStatus ?? "正在下载 \(downloading.title)…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("取消", role: .destructive) {
                            store.cancelDownload()
                        }
                        .font(.caption)
                    }
                }
            } else if let status = store.downloadStatus {
                Label(status, systemImage: store.downloadFailed ? "exclamationmark.triangle.fill" : "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(store.downloadFailed ? Color.red : Color.primary)
            }

            if let otaError = store.otaError {
                Label(otaError, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if isConnected {
                Menu {
                    ForEach(OfficialCarPackageKind.allCases) { kind in
                        Button(role: .destructive) {
                            pendingUninstallKind = kind
                        } label: {
                            Label("彻底卸载 \(kind.title)", systemImage: "trash.slash")
                        }
                    }
                } label: {
                    Label("彻底卸载官方套件（多空间清残留解决签名冲突）", systemImage: "trash.slash")
                        .font(.subheadline)
                        .foregroundStyle(.red)
                }
                .disabled(store.isInstalling)
            }

            installProgressFeedback
        } header: {
            Text("官方车机软件（学玩 OTA）")
        } footer: {
            Text("建议先在家庭 Wi-Fi / 5G 下“下载并校验”缓存在本机，上车连热点后离线一键推送安装。注意：领克 900 后排吸顶屏为独立 Android 设备，安装「后排控车」需先连接后排屏自己的热点。")
        }
    }

    private var targetUserPicker: some View {
        Picker("安装目标空间", selection: $store.selectedUserId) {
            Text("默认空间（不加 --user）").tag(AppSessionStore.defaultUserSentinel)
            Text("中控屏（user 12）").tag(12)
            Text("副驾屏（user 13）").tag(13)
            Text("后排娱乐屏（user 100）").tag(100)
            if let info = store.connectedDeviceInfo {
                ForEach(info.users.filter { ![12, 13, 100].contains($0.id) }) { user in
                    Text(user.displayLabel).tag(user.id)
                }
            }
        }
    }

    @ViewBuilder
    private func officialPackageRow(_ kind: OfficialCarPackageKind) -> some View {
        let meta = store.otaMetadata[kind]
        let cached = store.cachedOfficialAPKs[kind]
        let isDownloadingThis = store.downloadingKind == kind

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(kind.title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if let cached {
                    Text("已缓存 v\(cached.versionName)")
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.teal.opacity(0.15), in: Capsule())
                        .foregroundStyle(.teal)
                } else if let meta {
                    Text("v\(meta.versionName)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Text(kind.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)

            if let meta {
                Text("官方最新：v\(meta.versionName) (build \(meta.versionCode)) · \(ByteCountFormatter.string(fromByteCount: meta.size, countStyle: .file))")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            } else if let cached {
                Text("本地缓存：\(ByteCountFormatter.string(fromByteCount: cached.size, countStyle: .file)) · SHA \(cached.sha256.prefix(12))…")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                Button {
                    store.downloadOfficialPackage(kind)
                } label: {
                    Label(cached == nil ? "下载并校验" : "更新缓存", systemImage: "icloud.and.arrow.down")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .disabled(store.downloadingKind != nil || store.isInstalling)

                if cached != nil {
                    Button {
                        if kind == .lightboxRear && store.selectedUserId == 12 {
                            store.selectedUserId = 100
                        }
                        store.installOfficialPackage(kind)
                    } label: {
                        Label(isConnected ? "推送安装" : "待连车机", systemImage: "arrow.up.doc.fill")
                            .font(.caption)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!isConnected || store.isInstalling || isDownloadingThis)

                    Spacer()

                    Button(role: .destructive) {
                        store.deleteCachedOfficialPackage(kind)
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .disabled(store.isInstalling || isDownloadingThis)
                }
            }
            .padding(.top, 2)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var installProgressFeedback: some View {
        if store.isInstalling {
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: store.installProgress)
                Text(store.installStatus ?? "正在推送并安装…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if let status = store.installStatus {
            Label(status, systemImage: store.installFailed ? "exclamationmark.triangle.fill" : "checkmark.seal")
                .font(.caption)
                .foregroundStyle(store.installFailed ? Color.red : Color.primary)
        }

        if let output = store.installOutput {
            VStack(alignment: .leading, spacing: 4) {
                Text("车机安装回执").foregroundStyle(.secondary).font(.caption)
                Text(output)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
            }
        }
    }

    // MARK: - Discovery & Connection Sections

    private var discoverySection: some View {
        Section {
            LabeledContent("本机 Wi-Fi IP", value: store.localWiFiIP ?? "未检测到局域网 IP")

            if store.isScanning {
                HStack {
                    ProgressView()
                    Text("正在搜索车机 ADB 设备…")
                    Spacer()
                    Button("停止") { store.stopDiscovery() }
                }
            } else {
                Button {
                    editing = nil
                    store.startDiscovery(fullSubnet: false)
                } label: {
                    Label("快速探测车机热点网关（5555）", systemImage: "wifi")
                }

                Button {
                    editing = nil
                    store.startDiscovery(fullSubnet: true)
                } label: {
                    Label("扫描整个当前局域网（/24）", systemImage: "dot.radiowaves.left.and.right")
                }
            }

            ForEach(store.discoveredTargets) { target in
                Button {
                    store.selectTarget(target)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(target.host):\(String(target.port))")
                                .font(.body.monospaced())
                            Text("\(target.name) · \(target.source.rawValue)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if store.host == target.host && store.port == String(target.port) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.teal)
                        }
                    }
                }
                .foregroundStyle(.primary)
            }

            if !store.bonjourServices.isEmpty {
                ForEach(store.bonjourServices, id: \.self) { service in
                    Label(service, systemImage: "bonjour")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("自动发现车机")
        } footer: {
            Text("当前仅支持经典 ADB TCP 通道（如 5555 端口）；请先将 iPhone 连接到领克 900 车机热点并允许局域网权限。若扫描到 Android 无线调试 TLS（STLS）端口，目前暂不支持直接握手。")
        }
    }

    private var endpointSection: some View {
        Section {
            TextField("局域网 IPv4 地址（如 192.168.43.1）", text: $store.host)
                .keyboardType(.numbersAndPunctuation)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($editing, equals: .host)

            TextField("ADB 端口（通常为 5555）", text: $store.port)
                .keyboardType(.numberPad)
                .focused($editing, equals: .port)

            switch store.connectionState {
            case .connecting:
                Button(role: .destructive) {
                    store.disconnect()
                } label: {
                    Label("取消连接", systemImage: "xmark.circle")
                }
            case .connected:
                Button(role: .destructive) {
                    store.disconnect()
                } label: {
                    Label("断开 ADB 连接", systemImage: "eject")
                }
            case .disconnected, .failed:
                Button {
                    editing = nil
                    store.connectAuthenticated()
                } label: {
                    Label("连接并认证车机（完整 ADB）", systemImage: "cable.connector.horizontal")
                }
                .disabled(store.endpoint == nil)
            }

            if store.isProbing {
                HStack {
                    ProgressView()
                    Text("正在读取只读首包…")
                }
            } else {
                Button {
                    editing = nil
                    store.runReadOnlyProbe()
                } label: {
                    Label("仅探测 ADB 首包（只读诊断）", systemImage: "stethoscope")
                }
                .disabled(store.endpoint == nil)
            }
        } header: {
            Text("目标地址与连接")
        } footer: {
            Text("首次连接时，车机屏幕可能弹出“允许调试”提示，请核对“扫码与工具”页中的 RSA 指纹并在车机端点击允许。")
        }
    }

    @ViewBuilder
    private var statusSection: some View {
        switch store.connectionState {
        case .disconnected, .connected:
            EmptyView()
        case .connecting(let detail):
            Section("连接进度") {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(detail)
                        .font(.subheadline)
                }
            }
        case .failed(let message):
            Section("连接失败") {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        }

        if let probeResult = store.probeResult {
            Section("首包只读探测结果") {
                Label(probeResult, systemImage: store.probeFailed ? "exclamationmark.circle" : "info.circle")
                    .textSelection(.enabled)
            }
        }
    }

    private func deviceInfoSection(_ info: ADBDeviceInfo) -> some View {
        Section("已连接设备信息") {
            LabeledContent("厂商 / 型号", value: "\(info.manufacturer) \(info.model)")
            LabeledContent("Android 版本", value: info.androidVersion)
            LabeledContent("系统版本", value: info.buildDisplay)
            LabeledContent("屏幕分辨率", value: info.screenSize)
            LabeledContent("ADB 协议", value: String(format: "0x%08x（帧上限 %d KB）", info.protocolVersion, info.peerMaxData / 1024))
            if !info.users.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("检测到的用户空间").foregroundStyle(.secondary)
                    Text(info.users.map(\.displayLabel).joined(separator: "\n"))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
            if !info.lightboxPackages.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("已检测到相关包名").foregroundStyle(.secondary)
                    Text(info.lightboxPackages.joined(separator: "\n"))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
        }
    }

    // MARK: - Local Custom APK Section

    private var localAPKSection: some View {
        Section {
            Button {
                pickingAPK = true
            } label: {
                Label(store.apkFingerprint == nil ? "从「文件」选择本机 APK" : "更换本机 APK 文件", systemImage: "doc.badge.plus")
            }
            .disabled(store.isInstalling || store.isImportingAPK)

            Button {
                documentsFiles = LocalInspection.listDocumentsFiles()
            } label: {
                Label("刷新「我的 iPhone → 车机连接」目录（\(documentsFiles.count) 个文件）", systemImage: "folder")
            }
            .disabled(store.isInstalling || store.isImportingAPK)

            ForEach(documentsFiles, id: \.path) { fileURL in
                Button {
                    store.importCustomAPK(from: fileURL)
                } label: {
                    HStack {
                        Label(fileURL.lastPathComponent, systemImage: "doc.zipper")
                            .font(.subheadline)
                            .lineLimit(1)
                        Spacer()
                        Text("选用")
                            .font(.caption)
                            .foregroundStyle(.teal)
                    }
                }
                .foregroundStyle(.primary)
                .disabled(store.isInstalling || store.isImportingAPK)
            }

            if store.isImportingAPK {
                ProgressView("正在导入、校验 APK 与计算 SHA-256…")
            }

            if let fp = store.apkFingerprint {
                LabeledContent("已选文件", value: fp.name)
                LabeledContent("大小", value: ByteCountFormatter.string(fromByteCount: fp.size, countStyle: .file))
                VStack(alignment: .leading, spacing: 4) {
                    Text("SHA-256").foregroundStyle(.secondary)
                    Text(fp.sha256)
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                }

                Button {
                    store.installSelectedAPK()
                } label: {
                    Label(isConnected ? "推送并安装到目标空间" : "请先完成车机 ADB 连接", systemImage: "arrow.up.doc.fill")
                }
                .disabled(!isConnected || store.isInstalling || store.isImportingAPK)
            }

            if let apkError = store.customAPKError {
                Label(apkError, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.red)
            }
        } header: {
            Text("本地自定义 APK 安装")
        } footer: {
            Text("三种方式任选：1）点上方直接从「文件」选取；2）在系统「文件」App 把 APK 放进「我的 iPhone → 车机连接」后点刷新；3）在「文件」/ 微信 / QQ 点 APK 的「共享 → 车机连接」直接导入。")
        }
    }
}

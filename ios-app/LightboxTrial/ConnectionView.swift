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
            ScrollView {
                VStack(spacing: 16) {
                    connectionHeroCard
                    step1DiscoveryAndADBCard
                    if let info = store.connectedDeviceInfo {
                        deviceInfoCard(info)
                    }
                    step2OfficialOTACard
                    step3LocalAPKCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 28)
            }
            .background(Color(.systemGroupedBackground))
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

    // MARK: - Aurora Connection Hero

    private var connectionHeroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                AuroraIconBadge(
                    systemImage: isConnected ? "checkmark.shield.fill" : "arrow.down.app.fill",
                    colors: isConnected
                        ? [AuroraPalette.emerald, AuroraPalette.cyan]
                        : [AuroraPalette.cyan, AuroraPalette.electricBlue],
                    size: 46,
                    cornerRadius: 14
                )
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(isConnected ? "车机 ADB 已就绪" : "三步无线安装车机套件")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                        AuroraStatusPill(
                            text: isConnected ? "已认证" : "待连接",
                            tint: isConnected ? AuroraPalette.emerald : AuroraPalette.amber,
                            showDot: true,
                            darkSurface: true
                        )
                    }
                    Text("本机 Wi-Fi IP：\(store.localWiFiIP ?? "未检测到局域网 IP")")
                        .font(.caption.monospaced())
                        .foregroundStyle(.white.opacity(0.78))
                }
                Spacer()
            }

            AuroraLightbarAccent()

            HStack(spacing: 8) {
                stepBadge(num: "1", title: "连热点发现", active: !isConnected, done: isConnected)
                stepBadge(num: "2", title: "下包或选包", active: isConnected, done: !store.cachedOfficialAPKs.isEmpty || store.apkFingerprint != nil)
                stepBadge(num: "3", title: "多屏推送", active: isConnected, done: false)
            }

            if isConnected {
                NavigationLink {
                    CarAppsView(store: store)
                } label: {
                    HStack {
                        Label("进入车机多屏应用管理与权限体检", systemImage: "square.grid.2x2.fill")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(AuroraPalette.buttonGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .background(AuroraPalette.heroGradient, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(AuroraPalette.cyan.opacity(0.32), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.24), radius: 14, x: 0, y: 6)
    }

    private func stepBadge(num: String, title: String, active: Bool, done: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(num).circle.fill")
                .font(.caption)
                .foregroundStyle(done ? AuroraPalette.emerald : (active ? AuroraPalette.cyan : .white.opacity(0.5)))
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(done || active ? 0.95 : 0.6))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    // MARK: - Step 1: Discovery & ADB Connection Card

    private var step1DiscoveryAndADBCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle(step: "STEP 1", title: "连接车机热点与 ADB 握手", icon: "wifi", colors: [AuroraPalette.cyan, AuroraPalette.electricBlue])

            if store.isScanning {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在扫描车机 ADB 设备…")
                        .font(.subheadline)
                    Spacer()
                    Button("停止") { store.stopDiscovery() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            } else {
                HStack(spacing: 10) {
                    Button {
                        editing = nil
                        store.startDiscovery(fullSubnet: false)
                    } label: {
                        Label("快速探测热点网关", systemImage: "wifi")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)

                    Button {
                        editing = nil
                        store.startDiscovery(fullSubnet: true)
                    } label: {
                        Label("全网段 /24 扫描", systemImage: "dot.radiowaves.left.and.right")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                }
            }

            if !store.discoveredTargets.isEmpty {
                VStack(spacing: 8) {
                    ForEach(store.discoveredTargets) { target in
                        let selected = store.host == target.host && store.port == String(target.port)
                        Button {
                            store.selectTarget(target)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(target.host):\(String(target.port))")
                                        .font(.subheadline.monospaced().weight(.semibold))
                                    Text("\(target.name) · \(target.source.rawValue)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: selected ? "checkmark.circle.fill" : "chevron.right")
                                    .foregroundStyle(selected ? .teal : .secondary)
                            }
                            .padding(10)
                            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !store.bonjourServices.isEmpty {
                ForEach(store.bonjourServices, id: \.self) { service in
                    Label(service, systemImage: "bonjour")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            HStack(spacing: 10) {
                TextField("车机 IPv4（如 192.168.43.1）", text: $store.host)
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($editing, equals: .host)
                    .padding(10)
                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                TextField("端口", text: $store.port)
                    .keyboardType(.numberPad)
                    .focused($editing, equals: .port)
                    .frame(width: 78)
                    .padding(10)
                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            HStack(spacing: 10) {
                switch store.connectionState {
                case .connecting:
                    Button(role: .destructive) {
                        store.disconnect()
                    } label: {
                        Label("取消连接", systemImage: "xmark.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                case .connected:
                    Button(role: .destructive) {
                        store.disconnect()
                    } label: {
                        Label("断开 ADB 连接", systemImage: "eject")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                case .disconnected, .failed:
                    Button {
                        editing = nil
                        store.connectAuthenticated()
                    } label: {
                        Label("连接并认证车机", systemImage: "cable.connector.horizontal")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                    .disabled(store.endpoint == nil)
                }

                Button {
                    editing = nil
                    store.runReadOnlyProbe()
                } label: {
                    if store.isProbing {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("只读探测", systemImage: "stethoscope")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(store.endpoint == nil || store.isProbing)
            }

            if case .connecting(let detail) = store.connectionState {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if case .failed(let message) = store.connectionState {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }

            if let probeResult = store.probeResult {
                Label(probeResult, systemImage: store.probeFailed ? "exclamationmark.circle" : "info.circle")
                    .font(.caption)
                    .foregroundStyle(store.probeFailed ? .red : .secondary)
                    .textSelection(.enabled)
            }

            Text("仅支持经典 ADB TCP 通道（通常 5555 端口）；首次连接若车机弹出“允许调试”，请核对「工具与日志」页的 RSA 指纹后允许。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .auroraCard(cornerRadius: 18, accent: AuroraPalette.cyan)
    }

    // MARK: - Connected Device Info Card

    private func deviceInfoCard(_ info: ADBDeviceInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(step: "DEVICE", title: "已连接车机信息", icon: "cpu", colors: [AuroraPalette.emerald, AuroraPalette.cyan])
            infoRow("厂商 / 型号", "\(info.manufacturer) \(info.model)")
            infoRow("Android / 系统", "Android \(info.androidVersion) · \(info.buildDisplay)")
            infoRow("屏幕分辨率", info.screenSize)
            infoRow("ADB 协议", String(format: "0x%08x（帧上限 %d KB）", info.protocolVersion, info.peerMaxData / 1024))
            if !info.users.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("检测到的用户空间").font(.caption2).foregroundStyle(.secondary)
                    Text(info.users.map(\.displayLabel).joined(separator: "  |  "))
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                }
            }
            if !info.lightboxPackages.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("已安装相关套件").font(.caption2).foregroundStyle(.secondary)
                    Text(info.lightboxPackages.joined(separator: "\n"))
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                }
            }
        }
        .padding(16)
        .auroraCard(cornerRadius: 18, accent: AuroraPalette.emerald)
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.caption.weight(.medium)).multilineTextAlignment(.trailing)
        }
    }

    // MARK: - Step 2: Official OTA Packages Card

    private var step2OfficialOTACard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                sectionTitle(step: "STEP 2", title: "官方车机套件（学玩 OTA）", icon: "icloud.and.arrow.down.fill", colors: [AuroraPalette.electricBlue, AuroraPalette.violet])
                Spacer()
                if store.isCheckingOTA {
                    ProgressView().controlSize(.small)
                } else {
                    Button {
                        store.refreshOfficialCatalog()
                    } label: {
                        Label("查新版", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(store.downloadingKind != nil)
                }
            }

            HStack {
                Text("目标安装空间")
                    .font(.subheadline)
                Spacer()
                targetUserPicker
                    .pickerStyle(.menu)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

            Toggle("安装后自动补开悬浮窗权限并拉起服务", isOn: $store.enableLightboxPostSetup)
                .font(.caption)

            ForEach(OfficialCarPackageKind.allCases) { kind in
                officialPackageCard(kind)
            }

            if let downloading = store.downloadingKind {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: store.downloadProgress).tint(.teal)
                    HStack {
                        Text(store.downloadStatus ?? "正在下载 \(downloading.title)…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("取消", role: .destructive) { store.cancelDownload() }
                            .font(.caption)
                    }
                }
                .padding(10)
                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else if let status = store.downloadStatus {
                Label(status, systemImage: store.downloadFailed ? "exclamationmark.triangle.fill" : "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(store.downloadFailed ? Color.red : Color.teal)
            }

            if let otaError = store.otaError {
                Label(otaError, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            installProgressFeedback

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
                    Label("多空间彻底卸载官方套件（解决签名冲突）", systemImage: "trash.slash")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .disabled(store.isInstalling)
            }

            Text("建议在家庭 Wi-Fi / 5G 下提前“下载并校验”缓存，上车连热点后离线一键安装。后排吸顶屏为独立设备，安装「后排控车」需连接后排屏热点。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .auroraCard(cornerRadius: 18, accent: AuroraPalette.electricBlue)
    }

    private var targetUserPicker: some View {
        Picker("目标空间", selection: $store.selectedUserId) {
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

    private func officialPackageCard(_ kind: OfficialCarPackageKind) -> some View {
        let meta = store.otaMetadata[kind]
        let cached = store.cachedOfficialAPKs[kind]
        let isDownloadingThis = store.downloadingKind == kind

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(kind.title)
                    .font(.subheadline.weight(.bold))
                Spacer()
                if let cached {
                    AuroraStatusPill(text: "已缓存 v\(cached.versionName)", tint: AuroraPalette.emerald, showDot: false)
                } else if let meta {
                    Text("v\(meta.versionName)")
                        .font(.caption2.monospaced())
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

            HStack(spacing: 10) {
                Button {
                    store.downloadOfficialPackage(kind)
                } label: {
                    Label(cached == nil ? "下载并校验" : "更新缓存", systemImage: "icloud.and.arrow.down")
                        .font(.caption.weight(.medium))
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
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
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
        }
        .padding(12)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    @ViewBuilder
    private var installProgressFeedback: some View {
        if store.isInstalling {
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: store.installProgress).tint(.teal)
                Text(store.installStatus ?? "正在推送并安装…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else if let status = store.installStatus {
            Label(status, systemImage: store.installFailed ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                .font(.caption)
                .foregroundStyle(store.installFailed ? Color.red : Color.teal)
        }

        if let output = store.installOutput {
            VStack(alignment: .leading, spacing: 4) {
                Text("车机安装回执").foregroundStyle(.secondary).font(.caption2)
                Text(output)
                    .font(.caption2.monospaced())
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    // MARK: - Step 3: Local Custom APK Card

    private var step3LocalAPKCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle(step: "STEP 3", title: "本地自选 APK 推送安装", icon: "doc.badge.plus", colors: [AuroraPalette.amber, Color.orange])

            HStack(spacing: 10) {
                Button {
                    pickingAPK = true
                } label: {
                    Label(store.apkFingerprint == nil ? "从「文件」选 APK" : "更换 APK", systemImage: "doc.badge.plus")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .disabled(store.isInstalling || store.isImportingAPK)

                Button {
                    documentsFiles = LocalInspection.listDocumentsFiles()
                } label: {
                    Label("刷新目录（\(documentsFiles.count)）", systemImage: "folder")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .disabled(store.isInstalling || store.isImportingAPK)
            }

            if !documentsFiles.isEmpty {
                VStack(spacing: 6) {
                    ForEach(documentsFiles, id: \.path) { fileURL in
                        Button {
                            store.importCustomAPK(from: fileURL)
                        } label: {
                            HStack {
                                Label(fileURL.lastPathComponent, systemImage: "doc.zipper")
                                    .font(.caption)
                                    .lineLimit(1)
                                Spacer()
                                Text("选用")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.teal)
                            }
                            .padding(9)
                            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(store.isInstalling || store.isImportingAPK)
                    }
                }
            }

            if store.isImportingAPK {
                ProgressView("正在导入、校验 APK 与计算 SHA-256…")
                    .font(.caption)
            }

            if let fp = store.apkFingerprint {
                VStack(alignment: .leading, spacing: 6) {
                    infoRow("已选文件", fp.name)
                    infoRow("文件大小", ByteCountFormatter.string(fromByteCount: fp.size, countStyle: .file))
                    Text("SHA-256：\(fp.sha256)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)

                    Button {
                        store.installSelectedAPK()
                    } label: {
                        Label(isConnected ? "推送并安装到目标空间" : "请先完成上方车机 ADB 连接", systemImage: "arrow.up.doc.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                    .disabled(!isConnected || store.isInstalling || store.isImportingAPK)
                    .padding(.top, 4)
                }
                .padding(12)
                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if let apkError = store.customAPKError {
                Label(apkError, systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Text("三种导入方式：1）直接点上方从「文件」选取；2）在系统「文件」把 APK 放入「我的 iPhone → 领驭 900」后点刷新；3）在微信 / QQ / 文件中点 APK「共享 → 领驭 900」。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .auroraCard(cornerRadius: 18, accent: AuroraPalette.amber)
    }

    private func sectionTitle(step: String, title: String, icon: String, colors: [Color]) -> some View {
        HStack(spacing: 10) {
            AuroraIconBadge(systemImage: icon, colors: colors, size: 34, cornerRadius: 10)
            VStack(alignment: .leading, spacing: 1) {
                Text(step)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(colors.first ?? .teal)
                Text(title)
                    .font(.subheadline.weight(.bold))
            }
        }
    }
}

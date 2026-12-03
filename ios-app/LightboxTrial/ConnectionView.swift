import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct ConnectionView: View {
    @ObservedObject var store: AppSessionStore
    @FocusState private var editing: Field?
    @State private var pickingAPK = false
    @State private var apkError: String?
    @State private var inspectingAPK = false

    private enum Field { case host, port }

    var body: some View {
        NavigationStack {
            Form {
                discoverySection
                endpointSection
                statusSection
                if case .connected(let info) = store.connectionState {
                    deviceInfoSection(info)
                }
                apkInstallSection
            }
            .navigationTitle("车机连接与安装")
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { editing = nil }
                }
            }
            .fileImporter(isPresented: $pickingAPK, allowedContentTypes: [.item], onCompletion: handlePickedAPK)
            .onAppear { store.refreshNetworkInfo() }
        }
    }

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
            Text("请先将 iPhone 连接到领克 900 车机热点（或与测试设备处于同一局域网），并允许局域网权限。")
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
        case .disconnected:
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
        case .connected:
            EmptyView()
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

    private var isConnected: Bool {
        if case .connected = store.connectionState { return true }
        return false
    }

    private var apkInstallSection: some View {
        Section {
            Button {
                pickingAPK = true
            } label: {
                Label(store.apkFingerprint == nil ? "选择要推送的本地 APK" : "更换本地 APK 文件", systemImage: "doc.badge.plus")
            }
            .disabled(store.isInstalling || inspectingAPK)

            if inspectingAPK {
                ProgressView("正在校验 APK 与计算 SHA-256…")
            }

            if let fp = store.apkFingerprint {
                LabeledContent("文件名", value: fp.name)
                LabeledContent("大小", value: ByteCountFormatter.string(fromByteCount: fp.size, countStyle: .file))
                VStack(alignment: .leading, spacing: 4) {
                    Text("SHA-256").foregroundStyle(.secondary)
                    Text(fp.sha256)
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                }

                if store.isInstalling {
                    VStack(alignment: .leading, spacing: 8) {
                        ProgressView(value: store.installProgress)
                        Text(store.installStatus ?? "正在推送并安装…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Button {
                        store.installSelectedAPK()
                    } label: {
                        Label(isConnected ? "推送并安装到已连接车机" : "请先在上方完成车机 ADB 连接", systemImage: "arrow.up.doc.fill")
                    }
                    .disabled(!isConnected)
                }
            } else if !isConnected {
                Text("可先从 iPhone「文件」中预选车机 APK，连接并认证车机后即可一键推送安装。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let apkError {
                Label(apkError, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.red)
            }

            if let status = store.installStatus, !store.isInstalling {
                Label(status, systemImage: "checkmark.seal")
            }

            if let output = store.installOutput {
                VStack(alignment: .leading, spacing: 4) {
                    Text("pm install 返回").foregroundStyle(.secondary)
                    Text(output)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
        } header: {
            Text("车机 APK 安装")
        } footer: {
            Text("使用标准 ADB sync 上传到 /data/local/tmp 并执行 pm install -r -d，完成后自动清理临时文件。是否允许安装取决于车机系统策略。")
        }
    }

    private func handlePickedAPK(_ result: Result<URL, Error>) {
        apkError = nil
        switch result {
        case .failure(let error):
            if (error as NSError).code != NSUserCancelledError {
                apkError = error.localizedDescription
            }
        case .success(let url):
            inspectingAPK = true
            Task { @MainActor in
                defer { inspectingAPK = false }
                do {
                    let fp = try await Task.detached(priority: .userInitiated) {
                        try LocalInspection.fingerprint(url)
                    }.value
                    store.selectedAPKURL = url
                    store.apkFingerprint = fp
                    store.installStatus = nil
                    store.installOutput = nil
                    store.appendLog("已选择 APK：\(fp.name)（\(fp.size) 字节）")
                } catch {
                    apkError = error.localizedDescription
                }
            }
        }
    }
}

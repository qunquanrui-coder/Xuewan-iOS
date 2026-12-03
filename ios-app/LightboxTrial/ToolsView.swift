import Foundation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ToolsView: View {
    @ObservedObject var store: AppSessionStore
    @State private var pickingAPK = false
    @State private var inspectingAPK = false
    @State private var apkError: String?
    @State private var showingCameraScanner = false
    @State private var qrPhoto: PhotosPickerItem?
    @State private var qrError: String?
    @State private var confirmResetKey = false

    var body: some View {
        NavigationStack {
            Form {
                Section("实时诊断日志") {
                    NavigationLink {
                        DiagnosticsView(store: store)
                    } label: {
                        HStack {
                            Label("查看状态与运行日志", systemImage: "list.bullet.rectangle")
                            Spacer()
                            Text("\(store.logs.count) 条")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                qrSection
                apkFingerprintSection
                rsaKeySection
            }
            .navigationTitle("工具与日志")
            .fileImporter(isPresented: $pickingAPK, allowedContentTypes: [.item, .data, .content], onCompletion: inspectAPK)
            .task { store.ensureIdentityLoaded() }
            .task(id: qrPhoto) { await readQR(qrPhoto) }
            .sheet(isPresented: $showingCameraScanner) {
                QRScannerSheet { scannedText in
                    applyQRText(scannedText, source: "相机扫码")
                }
            }
            .confirmationDialog("重新生成 ADB RSA 密钥？", isPresented: $confirmResetKey, titleVisibility: .visible) {
                Button("重新生成", role: .destructive) { store.resetIdentity() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("重置后，之前已授权的车机或测试设备需要重新确认调试弹窗。")
            }
        }
    }

    private var qrSection: some View {
        Section {
            Button {
                showingCameraScanner = true
            } label: {
                Label("使用相机实时扫描二维码", systemImage: "camera.viewfinder")
            }

            PhotosPicker(selection: $qrPhoto, matching: .images) {
                Label("从照片读取二维码", systemImage: "photo.on.rectangle")
            }

            if let payload = store.lastQRPayload {
                LabeledContent("识别类型", value: payload.kindTitle)
                qrDetailView(payload)
                HStack {
                    Button("复制原始内容") {
                        UIPasteboard.general.string = payload.rawText
                    }
                    Spacer()
                    Button("清除", role: .destructive) {
                        qrPhoto = nil
                        store.lastQRPayload = nil
                        qrError = nil
                    }
                }
            }

            if let qrError {
                Label(qrError, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.red)
            }
        } header: {
            Text("车机二维码识别")
        } footer: {
            Text("支持识别车机绑定二维码、行车记录仪/热点 Wi-Fi 二维码与 ADB 无线配对二维码。所有识别均在本机完成。")
        }
    }

    @ViewBuilder
    private func qrDetailView(_ payload: QRPayload) -> some View {
        switch payload {
        case .adbPairing(let serviceName, let password):
            LabeledContent("服务名", value: serviceName)
            LabeledContent("配对码", value: password)
        case .wifiHotspot(let ssid, let password, let security):
            LabeledContent("热点名称", value: ssid)
            LabeledContent("加密方式", value: security)
            if !password.isEmpty {
                LabeledContent("密码", value: password)
                Button("复制热点密码") {
                    UIPasteboard.general.string = password
                }
            }
        case .url(let url):
            Link(destination: url) {
                Label(url.absoluteString, systemImage: "safari")
                    .font(.footnote)
            }
        case .json(let pairs, _):
            ForEach(pairs.indices, id: \.self) { idx in
                LabeledContent(pairs[idx].key, value: pairs[idx].value)
            }
        case .text(let value):
            Text(value)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
        }
    }

    private var apkFingerprintSection: some View {
        Section {
            Button {
                pickingAPK = true
            } label: {
                Label("选择 APK 校验指纹", systemImage: "doc.badge.plus")
            }
            .disabled(inspectingAPK)

            if inspectingAPK {
                ProgressView("计算 SHA-256")
            }
            if let fingerprint = store.apkFingerprint {
                LabeledContent("文件", value: fingerprint.name)
                LabeledContent("大小", value: "\(fingerprint.size.formatted()) 字节")
                VStack(alignment: .leading, spacing: 5) {
                    Text("SHA-256").foregroundStyle(.secondary)
                    Text(fingerprint.sha256)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
            if let apkError {
                Label(apkError, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.red)
            }
        } header: {
            Text("APK 指纹校验")
        }
    }

    private var rsaKeySection: some View {
        Section {
            LabeledContent("存储方式", value: store.keyPersisted ? "iOS Keychain 持久化" : "本次会话临时密钥")
            VStack(alignment: .leading, spacing: 5) {
                Text("RSA-2048 SHA-256 指纹").foregroundStyle(.secondary)
                Text(store.keyFingerprint)
                    .font(.system(.caption2, design: .monospaced))
                    .textSelection(.enabled)
            }
            Button("复制指纹") {
                UIPasteboard.general.string = store.keyFingerprint
            }
            Button("重新生成密钥", role: .destructive) {
                confirmResetKey = true
            }
        } header: {
            Text("本机 ADB 调试密钥")
        } footer: {
            Text("车机弹出“允许调试”对话框时，可核对此指纹确认来自本机 iPhone。")
        }
    }

    private func inspectAPK(_ result: Result<URL, Error>) {
        apkError = nil
        switch result {
        case .failure(let error):
            if (error as NSError).code != NSUserCancelledError { apkError = error.localizedDescription }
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
                    store.appendLog("已校验 APK：\(fp.name)（SHA-256 前 12 位 \(fp.sha256.prefix(12))）")
                } catch {
                    apkError = error.localizedDescription
                }
            }
        }
    }

    @MainActor
    private func readQR(_ item: PhotosPickerItem?) async {
        guard !Task.isCancelled else { return }
        qrError = nil
        guard let item else { return }
        do {
            let data = try await item.loadTransferable(type: Data.self)
            let text = try await Task.detached(priority: .userInitiated) {
                try LocalInspection.qrText(in: data)
            }.value
            try Task.checkCancellation()
            applyQRText(text, source: "照片识别")
        } catch {
            if !Task.isCancelled { qrError = error.localizedDescription }
        }
    }

    private func applyQRText(_ text: String, source: String) {
        let parsed = QRPayload.parse(text)
        store.lastQRPayload = parsed
        qrError = nil
        store.appendLog("\(source)识别到\(parsed.kindTitle)：\(text.prefix(80))")
    }
}

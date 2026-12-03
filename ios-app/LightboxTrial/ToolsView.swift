import Foundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ToolsView: View {
    @State private var pickingAPK = false
    @State private var inspectingAPK = false
    @State private var fingerprint: LocalInspection.APKFingerprint?
    @State private var apkError: String?
    @State private var qrPhoto: PhotosPickerItem?
    @State private var qrText: String?
    @State private var qrError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        pickingAPK = true
                    } label: {
                        Label("选择 APK", systemImage: "doc.badge.plus")
                    }
                    .disabled(inspectingAPK)

                    if inspectingAPK {
                        ProgressView("计算 SHA-256")
                    }
                    if let fingerprint {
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
                    }
                } header: {
                    Text("APK 指纹")
                }

                Section {
                    PhotosPicker(selection: $qrPhoto, matching: .images) {
                        Label("从照片读取二维码", systemImage: "qrcode.viewfinder")
                    }
                    if let qrText {
                        Text(qrText)
                            .font(.system(.footnote, design: .monospaced))
                            .textSelection(.enabled)
                        Button("清除内容") {
                            qrPhoto = nil
                            self.qrText = nil
                            qrError = nil
                        }
                    }
                    if let qrError {
                        Label(qrError, systemImage: "exclamationmark.circle")
                    }
                } header: {
                    Text("二维码预览")
                } footer: {
                    Text("二维码仅在本机解读，供核对内容。")
                }
            }
            .navigationTitle("文件与扫码")
            .fileImporter(isPresented: $pickingAPK, allowedContentTypes: [.data], onCompletion: inspect)
            .task(id: qrPhoto) { await readQR(qrPhoto) }
        }
    }

    private func inspect(_ result: Result<URL, Error>) {
        fingerprint = nil
        apkError = nil
        switch result {
        case .failure(let error):
            if (error as NSError).code != NSUserCancelledError { apkError = error.localizedDescription }
        case .success(let url):
            inspectingAPK = true
            Task { @MainActor in
                defer { inspectingAPK = false }
                do {
                    fingerprint = try await Task.detached(priority: .userInitiated) {
                        try LocalInspection.fingerprint(url)
                    }.value
                } catch {
                    apkError = error.localizedDescription
                }
            }
        }
    }

    @MainActor
    private func readQR(_ item: PhotosPickerItem?) async {
        guard !Task.isCancelled else { return }
        qrText = nil
        qrError = nil
        guard let item else { return }
        do {
            let data = try await item.loadTransferable(type: Data.self)
            let text = try await Task.detached(priority: .userInitiated) {
                try LocalInspection.qrText(in: data)
            }.value
            try Task.checkCancellation()
            qrText = text
        } catch {
            if !Task.isCancelled { qrError = error.localizedDescription }
        }
    }
}

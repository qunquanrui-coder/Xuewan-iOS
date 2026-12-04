import AVFoundation
import PhotosUI
import SwiftUI
import UIKit

struct QRScannerSheet: View {
    let onScan: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var errorMessage: String?
    @State private var torchEnabled = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var photoScanError: String?
    @State private var isReadingPhoto = false

    var body: some View {
        NavigationStack {
            ZStack {
                if let errorMessage {
                    VStack(spacing: 14) {
                        Image(systemName: "camera.fill")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text(errorMessage)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal)
                        PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                            Label("从相册选择二维码照片", systemImage: "photo.on.rectangle")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.teal)
                    }
                } else {
                    CameraQRScannerRepresentable(
                        torchEnabled: $torchEnabled,
                        onCodeDetected: { code in
                            onScan(code)
                            dismiss()
                        },
                        onFailure: { message in
                            errorMessage = message
                        }
                    )
                    .ignoresSafeArea(edges: .bottom)

                    VStack(spacing: 10) {
                        Spacer()
                        if isReadingPhoto {
                            ProgressView("正在识别相册二维码…")
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                        if let photoScanError {
                            Text(photoScanError)
                                .font(.caption)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Color.red.opacity(0.85), in: Capsule())
                        }
                        HStack(spacing: 12) {
                            Button {
                                torchEnabled.toggle()
                            } label: {
                                Label(torchEnabled ? "关灯" : "手电筒", systemImage: torchEnabled ? "flashlight.on.fill" : "flashlight.off.fill")
                                    .font(.footnote.weight(.medium))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(.ultraThinMaterial, in: Capsule())
                            }
                            .buttonStyle(.plain)

                            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                                Label("相册选图", systemImage: "photo.on.rectangle")
                                    .font(.footnote.weight(.medium))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(.ultraThinMaterial, in: Capsule())
                            }
                        }
                        Text("将车机二维码放入取景框内，或点「相册选图」识别截图")
                            .font(.footnote)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(.bottom, 24)
                    }
                }
            }
            .navigationTitle("扫描二维码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        Label("相册", systemImage: "photo")
                    }
                }
            }
            .task(id: selectedPhotoItem) {
                await decodePickedPhoto(selectedPhotoItem)
            }
        }
    }

    @MainActor
    private func decodePickedPhoto(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        photoScanError = nil
        isReadingPhoto = true
        defer {
            isReadingPhoto = false
            selectedPhotoItem = nil
        }
        do {
            let data = try await item.loadTransferable(type: Data.self)
            let decoded = try await Task.detached(priority: .userInitiated) {
                try LocalInspection.qrText(in: data)
            }.value
            guard !Task.isCancelled else { return }
            onScan(decoded)
            dismiss()
        } catch {
            if !Task.isCancelled {
                photoScanError = error.localizedDescription
            }
        }
    }
}

private struct CameraQRScannerRepresentable: UIViewControllerRepresentable {
    @Binding var torchEnabled: Bool
    let onCodeDetected: (String) -> Void
    let onFailure: (String) -> Void

    func makeUIViewController(context: Context) -> QRScannerViewController {
        let controller = QRScannerViewController()
        controller.onCodeDetected = onCodeDetected
        controller.onFailure = onFailure
        return controller
    }

    func updateUIViewController(_ uiViewController: QRScannerViewController, context: Context) {
        uiViewController.setTorch(enabled: torchEnabled)
    }
}

private final class QRScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCodeDetected: ((String) -> Void)?
    var onFailure: ((String) -> Void)?

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "app.xuewan.qr.camera")
    private var captureDevice: AVCaptureDevice?
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var didEmitCode = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        checkPermissionAndConfigure()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        setTorch(enabled: false)
        sessionQueue.async { [weak self] in
            if self?.session.isRunning == true {
                self?.session.stopRunning()
            }
        }
    }

    func setTorch(enabled: Bool) {
        sessionQueue.async { [weak self] in
            guard let device = self?.captureDevice, device.hasTorch else { return }
            do {
                try device.lockForConfiguration()
                device.torchMode = enabled ? .on : .off
                device.unlockForConfiguration()
            } catch {
                // Ignore torch hardware errors on unsupported devices.
            }
        }
    }

    private func checkPermissionAndConfigure() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    if granted {
                        self?.configureSession()
                    } else {
                        self?.onFailure?("未获得相机权限，请在系统设置中允许访问相机，或直接点击下方“从相册选择二维码照片”。")
                    }
                }
            }
        case .denied, .restricted:
            onFailure?("相机权限已关闭，请在“设置 → 车机连接”中开启，或直接从相册选择二维码照片。")
        @unknown default:
            onFailure?("无法访问相机。")
        }
    }

    private func configureSession() {
        guard let device = AVCaptureDevice.default(for: .video) else {
            onFailure?("当前设备没有可用的后置摄像头，可直接从相册选择二维码照片。")
            return
        }
        self.captureDevice = device
        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else {
                onFailure?("无法初始化摄像头输入。")
                return
            }
            session.addInput(input)

            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else {
                onFailure?("无法初始化二维码识别输出。")
                return
            }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            if output.availableMetadataObjectTypes.contains(.qr) {
                output.metadataObjectTypes = [.qr]
            } else {
                onFailure?("当前摄像头不支持二维码识别。")
                return
            }

            let preview = AVCaptureVideoPreviewLayer(session: session)
            preview.videoGravity = .resizeAspectFill
            preview.frame = view.bounds
            view.layer.insertSublayer(preview, at: 0)
            self.previewLayer = preview

            sessionQueue.async { [weak self] in
                self?.session.startRunning()
            }
        } catch {
            onFailure?("启动相机失败：\(error.localizedDescription)")
        }
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !didEmitCode,
              let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let value = readable.stringValue,
              !value.isEmpty else {
            return
        }
        didEmitCode = true
        setTorch(enabled: false)
        sessionQueue.async { [weak self] in
            self?.session.stopRunning()
        }
        onCodeDetected?(value)
    }
}

import PhotosUI
import SwiftUI
import UIKit

struct LightStudioView: View {
    @ObservedObject var store: AppSessionStore

    @State private var workName = "星河领克"
    @State private var workKind: LightStudioWorkKind = .staticImage
    @State private var duration: Double = 5.0
    @State private var editingSide = 0 // 0=前灯, 1=后灯
    @State private var frontConfig = LightStudioSideConfig(mode: .text, text: "LYNK & CO 900", colorPresetId: "cyan", motion: .still)
    @State private var rearConfig = LightStudioSideConfig(mode: .text, text: "LIGHTBOX", colorPresetId: "red", motion: .still)

    @State private var frontPhotoItem: PhotosPickerItem?
    @State private var rearPhotoItem: PhotosPickerItem?
    @State private var frontVideoItem: PhotosPickerItem?
    @State private var rearVideoItem: PhotosPickerItem?
    @State private var isLoadingVideo = false
    @State private var videoPreviewTask: Task<Void, Never>?

    @State private var isPlayingPreview = false
    @State private var previewProgress: Double = 0.0
    @State private var previewTickCount: Int = 0

    @State private var isExporting = false
    @State private var exportProgress: Double = 0.0
    @State private var exportStatus: String?
    @State private var exportIsError = false
    @State private var readyPackage: ReadyLightStudioPackage?

    @State private var showQRScanner = false
    @State private var isTransferring = false

    private let previewTimer = Timer.publish(every: 0.08, on: .main, in: .common).autoconnect()

    private var currentDraftSignature: String {
        let trimmed = workName.trimmingCharacters(in: .whitespacesAndNewlines)
        let durKey = workKind == .staticImage ? "static" : String(format: "%.1f", duration)
        return "\(trimmed)|\(workKind.rawValue)|\(durKey)|F:\(frontConfig.draftSignature)|R:\(rearConfig.draftSignature)"
    }

    private var activeReadyPackage: ReadyLightStudioPackage? {
        guard let pkg = readyPackage, pkg.draftSignature == currentDraftSignature else {
            return nil
        }
        return pkg
    }

    var body: some View {
        Form {
            previewSection
            metadataSection
            sideEditorSection
            exportAndSendSection
        }
        .navigationTitle("灯语创作工作室")
        .onReceive(previewTimer) { _ in
            guard isPlayingPreview else { return }
            let targetDuration = max(1.0, workKind == .staticImage ? 2.5 : duration)
            let step = 0.08 / targetDuration
            previewProgress = (previewProgress + step).truncatingRemainder(dividingBy: 1.0)
            previewTickCount += 1
            if workKind == .dynamicVideo && previewTickCount % 3 == 0 {
                let elapsed = previewProgress * targetDuration
                if frontConfig.mode == .video {
                    refreshVideoPreviewFrameAtTimeline(isRear: false, elapsed: elapsed)
                }
                if rearConfig.mode == .video {
                    refreshVideoPreviewFrameAtTimeline(isRear: true, elapsed: elapsed)
                }
            }
        }
        .onChange(of: frontPhotoItem) { newItem in
            loadPhoto(newItem, isRear: false)
        }
        .onChange(of: rearPhotoItem) { newItem in
            loadPhoto(newItem, isRear: true)
        }
        .onChange(of: frontVideoItem) { newItem in
            loadVideo(newItem, isRear: false)
        }
        .onChange(of: rearVideoItem) { newItem in
            loadVideo(newItem, isRear: true)
        }
        .onChange(of: frontConfig.videoStartTime) { newStart in
            refreshVideoPreviewFrame(isRear: false, seconds: newStart)
        }
        .onChange(of: rearConfig.videoStartTime) { newStart in
            refreshVideoPreviewFrame(isRear: true, seconds: newStart)
        }
        .onChange(of: workKind) { newKind in
            if newKind == .staticImage {
                isPlayingPreview = false
            }
        }
        .onChange(of: currentDraftSignature) { newSig in
            if let existing = readyPackage, existing.draftSignature != newSig {
                readyPackage = nil
                if !isExporting && !isTransferring {
                    exportIsError = false
                    exportStatus = "灯语内容或类型已变更，请重新生成灯语包后再发送。"
                }
            }
        }
        .onDisappear {
            isPlayingPreview = false
        }
        .sheet(isPresented: $showQRScanner) {
            QRScannerSheet { code in
                handleCarReceiveQR(code)
            }
        }
    }

    // MARK: - Live Pixel Matrix Preview

    private var previewSection: some View {
        let p = workKind == .staticImage ? 0.0 : previewProgress
        let frontImg = LightStudioRenderer.renderFrame(
            config: frontConfig,
            width: LightStudioCanvasSpec.frontWidth,
            height: LightStudioCanvasSpec.frontHeight,
            progress: p
        )
        let rearImg = LightStudioRenderer.renderFrame(
            config: rearConfig,
            width: LightStudioCanvasSpec.rearWidth,
            height: LightStudioCanvasSpec.rearHeight,
            progress: p
        )

        return Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("前灯实际像素预览（\(LightStudioCanvasSpec.frontWidth)×\(LightStudioCanvasSpec.frontHeight)）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if workKind == .dynamicVideo {
                        Button {
                            isPlayingPreview.toggle()
                        } label: {
                            Label(isPlayingPreview ? "暂停" : "动效预览", systemImage: isPlayingPreview ? "pause.circle.fill" : "play.circle.fill")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                    }
                }

                Image(uiImage: frontImg)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .padding(6)
                    .background(Color.black, in: RoundedRectangle(cornerRadius: 8))

                Text("后灯实际像素预览（\(LightStudioCanvasSpec.rearWidth)×\(LightStudioCanvasSpec.rearHeight)，左右各 123×8）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Image(uiImage: rearImg)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .padding(6)
                    .background(Color.black, in: RoundedRectangle(cornerRadius: 8))
            }
            .padding(.vertical, 4)
        } header: {
            Text("领克 900 前后交互灯珠画布")
        }
    }

    // MARK: - Work Metadata

    private var metadataSection: some View {
        Section("作品属性") {
            TextField("作品名称（1~20 字）", text: $workName)
                .autocorrectionDisabled()

            Picker("作品类型", selection: $workKind) {
                ForEach(LightStudioWorkKind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)

            if workKind == .dynamicVideo {
                Picker("动态时长", selection: $duration) {
                    ForEach(LightStudioCanvasSpec.supportedDurations, id: \.self) { sec in
                        Text("\(sec == 2.5 ? "2.5" : String(Int(sec))) 秒").tag(sec)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
    }

    // MARK: - Front / Rear Side Editor

    private var sideEditorSection: some View {
        let isRear = (editingSide == 1)
        let sideBinding = isRear ? $rearConfig : $frontConfig

        return Section("编辑前灯 / 后灯内容") {
            Picker("当前编辑侧", selection: $editingSide) {
                Text("前灯（\(LightStudioCanvasSpec.frontWidth)×\(LightStudioCanvasSpec.frontHeight)）").tag(0)
                Text("后灯（\(LightStudioCanvasSpec.rearWidth)×\(LightStudioCanvasSpec.rearHeight)）").tag(1)
            }
            .pickerStyle(.segmented)

            Picker("内容来源", selection: sideBinding.mode) {
                ForEach(LightStudioSideMode.allCases) { m in
                    Text(m.title).tag(m)
                }
            }
            .pickerStyle(.segmented)

            if sideBinding.wrappedValue.mode == .text {
                TextField("输入灯语文字", text: sideBinding.text)
                    .autocorrectionDisabled()

                VStack(alignment: .leading, spacing: 6) {
                    Text("灯珠颜色")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(LightStudioColorPreset.all) { preset in
                                let selected = sideBinding.wrappedValue.colorPresetId == preset.id
                                Button {
                                    sideBinding.colorPresetId.wrappedValue = preset.id
                                } label: {
                                    HStack(spacing: 5) {
                                        Circle()
                                            .fill(Color(preset.uiColor))
                                            .frame(width: 12, height: 12)
                                        Text(preset.name)
                                            .font(.caption)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(selected ? Color.teal.opacity(0.20) : Color.secondary.opacity(0.12), in: Capsule())
                                    .overlay(
                                        Capsule().stroke(selected ? Color.teal : Color.clear, lineWidth: 1.5)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            } else if sideBinding.wrappedValue.mode == .image {
                if isRear {
                    PhotosPicker(selection: $rearPhotoItem, matching: .images) {
                        Label(rearConfig.image == nil ? "从相册选择后灯图片" : "更换后灯图片", systemImage: "photo")
                    }
                } else {
                    PhotosPicker(selection: $frontPhotoItem, matching: .images) {
                        Label(frontConfig.image == nil ? "从相册选择前灯图片" : "更换前灯图片", systemImage: "photo")
                    }
                }

                HStack {
                    Text("画面缩放")
                        .font(.caption)
                    Slider(value: sideBinding.imageScale, in: 0.6...2.2)
                }
            } else if sideBinding.wrappedValue.mode == .video {
                if isRear {
                    PhotosPicker(selection: $rearVideoItem, matching: .videos) {
                        Label(rearConfig.videoURL == nil ? "从相册选择后灯视频" : "更换后灯视频", systemImage: "film")
                    }
                } else {
                    PhotosPicker(selection: $frontVideoItem, matching: .videos) {
                        Label(frontConfig.videoURL == nil ? "从相册选择前灯视频" : "更换前灯视频", systemImage: "film")
                    }
                }

                if isLoadingVideo {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("正在导入并解析相册视频…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                let vidDur = sideBinding.wrappedValue.videoDuration
                if vidDur > 0.2 {
                    let maxStart = max(0.0, vidDur - 0.5)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("截取起始时间")
                                .font(.caption)
                            Spacer()
                            Text(String(format: "%.1fs / %.1fs", sideBinding.wrappedValue.videoStartTime, vidDur))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.teal)
                        }
                        if maxStart > 0.1 {
                            Slider(value: sideBinding.videoStartTime, in: 0...maxStart)
                        }
                    }
                }

                if workKind == .dynamicVideo {
                    Picker("片尾不足时长处理", selection: sideBinding.videoEndBehavior) {
                        ForEach(LightStudioVideoEndBehavior.allCases) { behavior in
                            Text(behavior.title).tag(behavior)
                        }
                    }
                    .pickerStyle(.segmented)

                    if vidDur > 0.2 && sideBinding.wrappedValue.videoStartTime + duration > vidDur {
                        let remain = max(0, vidDur - sideBinding.wrappedValue.videoStartTime)
                        Text(String(format: "所选片段剩余 %.1fs < 目标时长 %.1fs，末尾将按「%@」处理（预览与导出一致）。", remain, duration, sideBinding.wrappedValue.videoEndBehavior.title))
                            .font(.caption2)
                            .foregroundStyle(Color.orange)
                    }
                }

                HStack {
                    Text("画面缩放")
                        .font(.caption)
                    Slider(value: sideBinding.imageScale, in: 0.6...2.2)
                }

                Text(workKind == .dynamicVideo
                     ? "导出时将自动按 30fps 截取所选片段并封装为车机兼容 H.264 MP4。"
                     : "当前为静态灯语模式，将截取视频起始帧生成静态 PNG；如需动态播放请切换到「动态灯语」。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text("当前侧已关闭（将导出为单侧作品，需车机支持单侧关闭模式）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if workKind == .dynamicVideo && sideBinding.wrappedValue.mode != .off && sideBinding.wrappedValue.mode != .video {
                Picker("动态效果", selection: sideBinding.motion) {
                    ForEach(LightStudioMotion.allCases) { m in
                        Text(m.title).tag(m)
                    }
                }
            }
        }
    }

    // MARK: - Export & Send to Car

    private var exportAndSendSection: some View {
        Section {
            if isExporting {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: exportProgress)
                    Text(exportStatus ?? "正在导出…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Button {
                    generateWorkPackage()
                } label: {
                    Label("1. 生成前后整套灯语包（edited-light.zip）", systemImage: "wand.and.stars")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .disabled(isTransferring)
            }

            if let pkg = activeReadyPackage {
                Button {
                    showQRScanner = true
                } label: {
                    HStack {
                        if isTransferring {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: "qrcode.viewfinder")
                        }
                        Text(isTransferring ? "正在发送到车机…" : "2. 扫码发送「\(pkg.workName)」· \(pkg.kind.title)（\(ByteCountFormatter.string(fromByteCount: Int64(pkg.zipData.count), countStyle: .file))）")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .disabled(isTransferring || isExporting)
            }

            if let status = exportStatus, !isExporting {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(exportIsError ? Color.red : Color.teal)
            }
        } header: {
            Text("导出与发送到车机")
        } footer: {
            Text("请连接车机热点后，在车机 LIGHTBOX MAX → 灯语创作中打开「接收手机剪辑」二维码，再点击上方扫码发送；动态/静态使用权限仍由车机端校验。")
        }
    }

    // MARK: - Actions

    private func loadPhoto(_ item: PhotosPickerItem?, isRear: Bool) {
        guard let item else { return }
        Task {
            if let data = try? await item.loadTransferable(type: Data.self),
               let img = UIImage(data: data) {
                await MainActor.run {
                    if isRear {
                        rearConfig.image = img
                        rearConfig.imageRevision += 1
                    } else {
                        frontConfig.image = img
                        frontConfig.imageRevision += 1
                    }
                }
            }
        }
    }

    private func loadVideo(_ item: PhotosPickerItem?, isRear: Bool) {
        guard let item else { return }
        isLoadingVideo = true
        Task {
            defer { Task { @MainActor in self.isLoadingVideo = false } }
            do {
                guard let picked = try await item.loadTransferable(type: LightStudioPickedMovie.self) else {
                    return
                }
                let info = await LightStudioRenderer.inspectVideo(url: picked.url)
                await MainActor.run {
                    if isRear {
                        if let old = rearConfig.videoURL, old != picked.url {
                            try? FileManager.default.removeItem(at: old)
                        }
                        rearConfig.videoURL = picked.url
                        rearConfig.videoDuration = info.duration
                        rearConfig.videoStartTime = 0
                        rearConfig.videoPreviewFrame = info.previewFrame
                        rearConfig.videoRevision += 1
                    } else {
                        if let old = frontConfig.videoURL, old != picked.url {
                            try? FileManager.default.removeItem(at: old)
                        }
                        frontConfig.videoURL = picked.url
                        frontConfig.videoDuration = info.duration
                        frontConfig.videoStartTime = 0
                        frontConfig.videoPreviewFrame = info.previewFrame
                        frontConfig.videoRevision += 1
                    }
                    if self.workKind == .staticImage {
                        self.workKind = .dynamicVideo
                    }
                    self.exportIsError = false
                    self.exportStatus = String(format: "已导入相册视频（%.1f 秒），可拖动截取起点后生成动态灯语包。", info.duration)
                    store.appendLog("灯语创作导入\(isRear ? "后灯" : "前灯")视频成功（\(String(format: "%.1f", info.duration))s）。")
                }
            } catch {
                await MainActor.run {
                    self.exportIsError = true
                    self.exportStatus = "导入相册视频失败：\(error.localizedDescription)"
                    store.appendLog("灯语创作导入视频失败：\(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    private func refreshVideoPreviewFrame(isRear: Bool, seconds: Double) {
        let url = isRear ? rearConfig.videoURL : frontConfig.videoURL
        guard let url else { return }
        videoPreviewTask?.cancel()
        videoPreviewTask = Task {
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard !Task.isCancelled else { return }
            let frame = await Task.detached(priority: .userInitiated) {
                LightStudioRenderer.extractVideoFrame(url: url, at: seconds)
            }.value
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if isRear {
                    if self.rearConfig.videoURL == url {
                        self.rearConfig.videoPreviewBlackout = false
                        self.rearConfig.videoPreviewFrame = frame
                    }
                } else {
                    if self.frontConfig.videoURL == url {
                        self.frontConfig.videoPreviewBlackout = false
                        self.frontConfig.videoPreviewFrame = frame
                    }
                }
            }
        }
    }

    private func refreshVideoPreviewFrameAtTimeline(isRear: Bool, elapsed: Double) {
        let cfg = isRear ? rearConfig : frontConfig
        guard let url = cfg.videoURL else { return }
        guard let sampleSec = LightStudioVideoTimeline.sampleTime(
            start: cfg.videoStartTime,
            elapsed: elapsed,
            sourceDuration: cfg.videoDuration,
            endBehavior: cfg.videoEndBehavior
        ) else {
            if isRear {
                rearConfig.videoPreviewBlackout = true
            } else {
                frontConfig.videoPreviewBlackout = true
            }
            return
        }
        Task.detached(priority: .utility) {
            let frame = LightStudioRenderer.extractVideoFrame(url: url, at: sampleSec)
            await MainActor.run {
                if isRear {
                    if self.rearConfig.videoURL == url {
                        self.rearConfig.videoPreviewBlackout = false
                        if let frame { self.rearConfig.videoPreviewFrame = frame }
                    }
                } else {
                    if self.frontConfig.videoURL == url {
                        self.frontConfig.videoPreviewBlackout = false
                        if let frame { self.frontConfig.videoPreviewFrame = frame }
                    }
                }
            }
        }
    }

    private func generateWorkPackage() {
        guard !isExporting else { return }
        isExporting = true
        exportProgress = 0
        exportIsError = false
        exportStatus = "正在生成前后整套作品…"
        readyPackage = nil

        let name = workName.trimmingCharacters(in: .whitespacesAndNewlines)
        let kind = workKind
        let dur = duration
        let f = frontConfig
        let r = rearConfig
        let signature = currentDraftSignature

        Task {
            defer { isExporting = false }
            do {
                let result = try await LightStudioRenderer.exportPackage(
                    name: name,
                    kind: kind,
                    duration: dur,
                    front: f,
                    rear: r
                ) { progress, msg in
                    Task { @MainActor in
                        self.exportProgress = progress
                        self.exportStatus = msg
                    }
                }
                if self.currentDraftSignature == signature {
                    self.readyPackage = ReadyLightStudioPackage(
                        zipData: result.zipData,
                        kind: kind,
                        singleSide: result.singleSide,
                        workName: name,
                        duration: dur,
                        draftSignature: signature
                    )
                    self.exportIsError = false
                    self.exportStatus = "整套作品包（\(kind.title)）已生成，连接车机热点后点击「扫码发送到车机」。"
                } else {
                    self.readyPackage = nil
                    self.exportIsError = false
                    self.exportStatus = "导出期间编辑内容已变更，请重新生成最新灯语包。"
                }
                store.appendLog("灯语创作打包完成：「\(name)」（\(kind.title)，\(result.zipData.count) 字节）")
            } catch {
                exportIsError = true
                exportStatus = error.localizedDescription
                store.appendLog("灯语创作导出失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func handleCarReceiveQR(_ rawCode: String) {
        guard let pkg = activeReadyPackage else {
            exportIsError = true
            exportStatus = "灯语内容已修改，请先重新生成最新灯语包后再扫码发送。"
            return
        }
        guard let endpoint = LightStudioReceiveEndpoint.parse(qrString: rawCode) else {
            exportIsError = true
            exportStatus = LightStudioExportError.invalidQR.localizedDescription
            store.appendLog("灯语发送扫码失败：不是有效的车机「接收手机剪辑」二维码。", isError: true)
            return
        }

        isTransferring = true
        exportIsError = false
        exportStatus = "已识别车机接收端 \(endpoint.host):\(endpoint.port)，正在校验…"

        Task {
            defer { isTransferring = false }
            do {
                let msg = try await LightStudioTransferClient.shared.sendToCar(
                    endpoint: endpoint,
                    zipData: pkg.zipData,
                    kind: pkg.kind,
                    singleSide: pkg.singleSide
                ) { stepText in
                    Task { @MainActor in
                        self.exportStatus = stepText
                    }
                }
                exportIsError = false
                exportStatus = msg
                store.appendLog("灯语创作发送成功：「\(pkg.workName)」（\(pkg.kind.title)）")
            } catch {
                exportIsError = true
                exportStatus = error.localizedDescription
                store.appendLog("灯语创作发送失败：\(error.localizedDescription)", isError: true)
            }
        }
    }
}

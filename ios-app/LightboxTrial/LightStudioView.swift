import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct LightStudioView: View {
    @ObservedObject var store: AppSessionStore
    @ObservedObject var studio: LightStudioDraftStore

    init(store: AppSessionStore) {
        self.store = store
        self.studio = store.lightStudio
    }

    @State private var frontPhotoItem: PhotosPickerItem?
    @State private var rearPhotoItem: PhotosPickerItem?
    @State private var frontVideoItem: PhotosPickerItem?
    @State private var rearVideoItem: PhotosPickerItem?
    @State private var isLoadingVideo = false
    @State private var videoPreviewTask: Task<Void, Never>?

    @State private var isPlayingPreview = false
    @State private var previewProgress: Double = 0.0
    @State private var previewTickCount: Int = 0
    @State private var showLEDMatrixGrid = true

    @State private var pickingCustomFont = false
    @State private var importedFonts: [LightStudioImportedFont] = LightStudioCustomFontManager.listImportedFonts()

    @State private var isExporting = false
    @State private var exportProgress: Double = 0.0

    @State private var showQRScanner = false
    @State private var isTransferring = false

    private static var fontImportTypes: [UTType] {
        var types: [UTType] = [.font, .data]
        if let ttf = UTType(filenameExtension: "ttf") { types.append(ttf) }
        if let otf = UTType(filenameExtension: "otf") { types.append(otf) }
        return types
    }

    private let previewTimer = Timer.publish(every: 0.08, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            previewSection
            templatesSection
            savedWorksSection
            metadataSection
            sideEditorSection
            exportAndSendSection
        }
        .navigationTitle("灯语创作工作室")
        .onReceive(previewTimer) { _ in
            guard isPlayingPreview else { return }
            let targetDuration = max(1.0, studio.workKind == .staticImage ? 2.5 : studio.duration)
            let step = 0.08 / targetDuration
            previewProgress = (previewProgress + step).truncatingRemainder(dividingBy: 1.0)
            previewTickCount += 1
            if studio.workKind == .dynamicVideo && previewTickCount % 3 == 0 {
                let elapsed = previewProgress * targetDuration
                if studio.frontConfig.mode == .video {
                    refreshVideoPreviewFrameAtTimeline(isRear: false, elapsed: elapsed)
                }
                if studio.rearConfig.mode == .video {
                    refreshVideoPreviewFrameAtTimeline(isRear: true, elapsed: elapsed)
                }
            }
        }
        .onAppear {
            consumePendingCarEndpointIfNeeded()
        }
        .onChange(of: store.pendingLightStudioEndpoint) { _ in
            consumePendingCarEndpointIfNeeded()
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
        .onChange(of: studio.frontConfig.videoStartTime) { newStart in
            refreshVideoPreviewFrame(isRear: false, seconds: newStart)
        }
        .onChange(of: studio.rearConfig.videoStartTime) { newStart in
            refreshVideoPreviewFrame(isRear: true, seconds: newStart)
        }
        .onChange(of: studio.workKind) { newKind in
            if newKind == .staticImage {
                isPlayingPreview = false
                studio.frontConfig.videoPreviewBlackout = false
                studio.rearConfig.videoPreviewBlackout = false
            }
        }
        .onChange(of: studio.currentDraftSignature) { newSig in
            if let existing = studio.readyPackage, existing.draftSignature != newSig {
                studio.readyPackage = nil
                if !isExporting && !isTransferring {
                    studio.exportIsError = false
                    studio.exportStatus = "灯语内容或类型已变更，请重新生成灯语包后再发送。"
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
        .fileImporter(
            isPresented: $pickingCustomFont,
            allowedContentTypes: Self.fontImportTypes,
            allowsMultipleSelection: false
        ) { result in
            handleCustomFontImport(result)
        }
    }

    // MARK: - Live Pixel Matrix Preview

    private var previewSection: some View {
        let p = studio.workKind == .staticImage ? 0.0 : previewProgress
        let frontImg = LightStudioRenderer.renderFrame(
            config: studio.frontConfig,
            width: LightStudioCanvasSpec.frontWidth,
            height: LightStudioCanvasSpec.frontHeight,
            progress: p,
            isRearDualStrip: false
        )
        let rearImg = LightStudioRenderer.renderFrame(
            config: studio.rearConfig,
            width: LightStudioCanvasSpec.rearWidth,
            height: LightStudioCanvasSpec.rearHeight,
            progress: p,
            isRearDualStrip: true
        )

        return Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("前灯实际像素预览（\(LightStudioCanvasSpec.frontWidth)×\(LightStudioCanvasSpec.frontHeight)）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        showLEDMatrixGrid.toggle()
                    } label: {
                        Label("LED点阵", systemImage: showLEDMatrixGrid ? "circle.grid.3x3.fill" : "circle.grid.3x3")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .tint(showLEDMatrixGrid ? .teal : .secondary)

                    if studio.workKind == .dynamicVideo {
                        Button {
                            isPlayingPreview.toggle()
                        } label: {
                            Label(isPlayingPreview ? "暂停" : "动效预览", systemImage: isPlayingPreview ? "pause.circle.fill" : "play.circle.fill")
                                .font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .tint(.teal)
                    }
                }

                Image(uiImage: frontImg)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .overlay {
                        if showLEDMatrixGrid {
                            LEDMatrixMaskOverlay(pitch: 4.5)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .padding(8)
                    .background(Color.black, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(AuroraPalette.cyan.opacity(0.42), lineWidth: 1)
                    )
                    .shadow(color: AuroraPalette.cyan.opacity(0.20), radius: 8)

                HStack {
                    Text("后灯实际像素预览（\(LightStudioCanvasSpec.rearWidth)×\(LightStudioCanvasSpec.rearHeight)，左右各 123×8）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(studio.rearConfig.rearLayout.title)
                        .font(.caption2)
                        .foregroundStyle(.teal)
                }

                ZStack {
                    Image(uiImage: rearImg)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .overlay {
                            if showLEDMatrixGrid {
                                LEDMatrixMaskOverlay(pitch: 4.0)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .padding(8)
                        .background(Color.black, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color.red.opacity(0.42), lineWidth: 1)
                        )
                        .shadow(color: Color.red.opacity(0.18), radius: 8)

                    // Physical Lynk & Co 900 center tail emblem gap indicator
                    VStack(spacing: 1) {
                        Rectangle()
                            .fill(Color.white.opacity(0.35))
                            .frame(width: 1, height: 10)
                        Text("车标")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white.opacity(0.8))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.black.opacity(0.85), in: Capsule())
                        Rectangle()
                            .fill(Color.white.opacity(0.35))
                            .frame(width: 1, height: 10)
                    }
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text("领克 900 前后交互灯珠画布")
        }
    }

    // MARK: - One-Click Templates & Saved Works Favorites

    private var templatesSection: some View {
        Section("一键场景模板") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(LightStudioTemplate.presets) { tpl in
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            studio.applyTemplate(tpl)
                        } label: {
                            Label(tpl.title, systemImage: "sparkles")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .tint(.teal)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var savedWorksSection: some View {
        Section {
            HStack {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    studio.saveCurrentWorkToLibrary()
                } label: {
                    Label("收藏当前方案到我的作品库", systemImage: "bookmark.fill")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                Spacer()
                if !studio.savedWorks.isEmpty {
                    Text("\(studio.savedWorks.count) 个收藏")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if !studio.savedWorks.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(studio.savedWorks) { saved in
                            HStack(spacing: 6) {
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    studio.loadSavedWork(saved)
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "star.fill")
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                        Text(saved.workName)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(.primary)
                                    }
                                }
                                .buttonStyle(.plain)

                                Button {
                                    studio.deleteSavedWork(id: saved.id)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.secondary.opacity(0.12), in: Capsule())
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        } header: {
            Text("我的灯语收藏夹")
        } footer: {
            Text("可保存多个常用文字/模板方案（如临时停靠、节日祝福、车友暗号），随时一键切换并生成推送。")
        }
    }

    // MARK: - Work Metadata

    private var metadataSection: some View {
        Section("作品属性") {
            TextField("作品名称（1~20 字）", text: $studio.workName)
                .autocorrectionDisabled()

            Picker("作品类型", selection: $studio.workKind) {
                ForEach(LightStudioWorkKind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)

            if studio.workKind == .dynamicVideo {
                Picker("动态时长", selection: $studio.duration) {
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
        let isRear = (studio.editingSide == 1)
        let sideBinding = isRear ? $studio.rearConfig : $studio.frontConfig

        return Section("编辑前灯 / 后灯内容") {
            Picker("当前编辑侧", selection: $studio.editingSide) {
                Text("前灯（\(LightStudioCanvasSpec.frontWidth)×\(LightStudioCanvasSpec.frontHeight)）").tag(0)
                Text("后灯（\(LightStudioCanvasSpec.rearWidth)×\(LightStudioCanvasSpec.rearHeight)）").tag(1)
            }
            .pickerStyle(.segmented)

            if isRear {
                Picker("后灯双段排布", selection: $studio.rearConfig.rearLayout) {
                    ForEach(LightStudioRearLayout.allCases) { layout in
                        Text(layout.title).tag(layout)
                    }
                }
                .pickerStyle(.segmented)
            }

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

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("自定义字体（.ttf / .otf ≤ 10 MB）", systemImage: "textformat")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(sideBinding.wrappedValue.customFontName ?? "系统默认粗体")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.teal)
                            .lineLimit(1)
                    }

                    HStack(spacing: 8) {
                        Button {
                            pickingCustomFont = true
                        } label: {
                            Label("从“文件”导入字体", systemImage: "folder.badge.plus")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .tint(.teal)

                        if sideBinding.wrappedValue.customFontPath != nil {
                            Button("恢复默认") {
                                sideBinding.customFontPath.wrappedValue = nil
                                sideBinding.customFontName.wrappedValue = nil
                            }
                            .font(.caption)
                            .buttonStyle(.bordered)
                        }
                    }

                    if !importedFonts.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(importedFonts) { font in
                                    let active = sideBinding.wrappedValue.customFontPath == font.path
                                    Button {
                                        sideBinding.customFontPath.wrappedValue = font.path
                                        sideBinding.customFontName.wrappedValue = font.displayName
                                    } label: {
                                        Text(font.displayName)
                                            .font(.caption2.weight(active ? .semibold : .regular))
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 5)
                                            .background(active ? Color.teal.opacity(0.20) : Color.secondary.opacity(0.12), in: Capsule())
                                            .overlay(
                                                Capsule().stroke(active ? Color.teal : Color.clear, lineWidth: 1)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("字号比例")
                            .font(.caption)
                        Spacer()
                        Text("\(Int((sideBinding.wrappedValue.fontScale * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.teal)
                    }
                    Slider(value: sideBinding.fontScale, in: 0.6...1.3, step: 0.05)
                }
            } else if sideBinding.wrappedValue.mode == .image {
                if isRear {
                    PhotosPicker(selection: $rearPhotoItem, matching: .images) {
                        Label(studio.rearConfig.image == nil ? "从相册选择后灯图片 / GIF 动图" : "更换后灯图片 / GIF 动图", systemImage: "photo")
                    }
                } else {
                    PhotosPicker(selection: $frontPhotoItem, matching: .images) {
                        Label(studio.frontConfig.image == nil ? "从相册选择前灯图片 / GIF 动图" : "更换前灯图片 / GIF 动图", systemImage: "photo")
                    }
                }

                if sideBinding.wrappedValue.isAnimatedGIF {
                    Label(
                        "已载入 GIF 动图（\(sideBinding.wrappedValue.gifFrames.count) 帧，约 \(String(format: "%.1f", sideBinding.wrappedValue.gifTotalDuration))s），将逐帧编码为动态灯语",
                        systemImage: "sparkles.tv"
                    )
                    .font(.caption2)
                    .foregroundStyle(.teal)
                }

                mediaFramingSliders(sideBinding)
            } else if sideBinding.wrappedValue.mode == .video {
                if isRear {
                    PhotosPicker(selection: $rearVideoItem, matching: .videos) {
                        Label(studio.rearConfig.videoURL == nil ? "从相册选择后灯视频" : "更换后灯视频", systemImage: "film")
                    }
                } else {
                    PhotosPicker(selection: $frontVideoItem, matching: .videos) {
                        Label(studio.frontConfig.videoURL == nil ? "从相册选择前灯视频" : "更换前灯视频", systemImage: "film")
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

                if studio.workKind == .dynamicVideo {
                    Picker("片尾不足时长处理", selection: sideBinding.videoEndBehavior) {
                        ForEach(LightStudioVideoEndBehavior.allCases) { behavior in
                            Text(behavior.title).tag(behavior)
                        }
                    }
                    .pickerStyle(.segmented)

                    if vidDur > 0.2 && sideBinding.wrappedValue.videoStartTime + studio.duration > vidDur {
                        let remain = max(0, vidDur - sideBinding.wrappedValue.videoStartTime)
                        Text(String(format: "所选片段剩余 %.1fs < 目标时长 %.1fs，末尾将按「%@」处理（预览与导出一致）。", remain, studio.duration, sideBinding.wrappedValue.videoEndBehavior.title))
                            .font(.caption2)
                            .foregroundStyle(Color.orange)
                    }
                }

                mediaFramingSliders(sideBinding)

                Text(studio.workKind == .dynamicVideo
                     ? "导出时将自动按 30fps 截取所选片段并封装为车机兼容 H.264 MP4。"
                     : "当前为静态灯语模式，将截取视频起始帧生成静态 PNG；如需动态播放请切换到「动态灯语」。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text("当前侧已关闭（将导出为单侧作品，需车机支持单侧关闭模式）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if studio.workKind == .dynamicVideo && sideBinding.wrappedValue.mode != .off && sideBinding.wrappedValue.mode != .video {
                Picker("动态效果", selection: sideBinding.motion) {
                    ForEach(LightStudioMotion.allCases) { m in
                        Text(m.title).tag(m)
                    }
                }

                if sideBinding.wrappedValue.motion != .still {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("动效速度")
                                .font(.caption)
                            Spacer()
                            Text(String(format: "%.1fx", sideBinding.wrappedValue.motionSpeed))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.teal)
                        }
                        Slider(value: sideBinding.motionSpeed, in: 0.5...2.5, step: 0.1)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func mediaFramingSliders(_ sideBinding: Binding<LightStudioSideConfig>) -> some View {
        HStack {
            Text("画面缩放")
                .font(.caption)
            Slider(value: sideBinding.imageScale, in: 0.6...2.2)
        }
        HStack {
            Text("左右取景")
                .font(.caption)
            Slider(value: sideBinding.panX, in: -1.0...1.0)
        }
        HStack {
            Text("上下取景")
                .font(.caption)
            Slider(value: sideBinding.panY, in: -1.0...1.0)
        }
    }

    // MARK: - Export & Send to Car

    private var exportAndSendSection: some View {
        Section {
            if isExporting {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: exportProgress)
                    Text(studio.exportStatus ?? "正在导出…")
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

            if let pkg = studio.activeReadyPackage {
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

                if let shareURL = pkg.localShareURL {
                    ShareLink(item: shareURL, preview: SharePreview("\(pkg.workName)-edited-light.zip")) {
                        Label("保存到“文件”或分享给车友（ZIP）", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }

            if let status = studio.exportStatus, !isExporting {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(studio.exportIsError ? Color.red : Color.teal)
            }
        } header: {
            Text("导出与发送到车机")
        } footer: {
            Text("请连接车机热点后，在车机 LIGHTBOX MAX → 灯语创作中打开「接收手机剪辑」二维码，再点击上方扫码发送；动态/静态使用权限仍由车机端校验。")
        }
    }

    // MARK: - Actions

    private func consumePendingCarEndpointIfNeeded() {
        guard let ep = store.pendingLightStudioEndpoint else { return }
        store.pendingLightStudioEndpoint = nil
        if let pkg = studio.activeReadyPackage {
            sendPackage(pkg, to: ep)
        } else {
            studio.exportIsError = false
            studio.exportStatus = "已识别车机接收端 \(ep.host):\(ep.port)，请先点「1. 生成前后整套灯语包」后再扫码发送。"
        }
    }

    private func loadPhoto(_ item: PhotosPickerItem?, isRear: Bool) {
        guard let item else { return }
        Task {
            guard let data = try? await item.loadTransferable(type: Data.self) else { return }
            let decodedGIF = await Task.detached(priority: .userInitiated) {
                LightStudioGIFDecoder.decode(data: data)
            }.value
            let staticImg = decodedGIF?.frames.first ?? UIImage(data: data)
            guard let img = staticImg else { return }
            await MainActor.run {
                if isRear {
                    studio.rearConfig.image = img
                    studio.rearConfig.gifFrames = decodedGIF?.frames ?? []
                    studio.rearConfig.gifTotalDuration = decodedGIF?.totalDuration ?? 0
                    studio.rearConfig.imageRevision += 1
                } else {
                    studio.frontConfig.image = img
                    studio.frontConfig.gifFrames = decodedGIF?.frames ?? []
                    studio.frontConfig.gifTotalDuration = decodedGIF?.totalDuration ?? 0
                    studio.frontConfig.imageRevision += 1
                }
                if let gif = decodedGIF {
                    studio.workKind = .dynamicVideo
                    isPlayingPreview = true
                    studio.exportIsError = false
                    studio.exportStatus = "已导入 GIF 动图（\(gif.frames.count) 帧），已自动切换为动态灯语模式。"
                    store.appendLog("灯语创作导入\(isRear ? "后灯" : "前灯") GIF 动图（\(gif.frames.count) 帧）。")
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
                        if let old = studio.rearConfig.videoURL, old != picked.url {
                            try? FileManager.default.removeItem(at: old)
                        }
                        studio.rearConfig.videoURL = picked.url
                        studio.rearConfig.videoDuration = info.duration
                        studio.rearConfig.videoStartTime = 0
                        studio.rearConfig.videoPreviewBlackout = false
                        studio.rearConfig.videoPreviewFrame = info.previewFrame
                        studio.rearConfig.videoRevision += 1
                    } else {
                        if let old = studio.frontConfig.videoURL, old != picked.url {
                            try? FileManager.default.removeItem(at: old)
                        }
                        studio.frontConfig.videoURL = picked.url
                        studio.frontConfig.videoDuration = info.duration
                        studio.frontConfig.videoStartTime = 0
                        studio.frontConfig.videoPreviewBlackout = false
                        studio.frontConfig.videoPreviewFrame = info.previewFrame
                        studio.frontConfig.videoRevision += 1
                    }
                    if studio.workKind == .staticImage {
                        studio.workKind = .dynamicVideo
                    }
                    studio.exportIsError = false
                    studio.exportStatus = String(format: "已导入相册视频（%.1f 秒），可拖动截取起点后生成动态灯语包。", info.duration)
                    store.appendLog("灯语创作导入\(isRear ? "后灯" : "前灯")视频成功（\(String(format: "%.1f", info.duration))s）。")
                }
            } catch {
                await MainActor.run {
                    studio.exportIsError = true
                    studio.exportStatus = "导入相册视频失败：\(error.localizedDescription)"
                    store.appendLog("灯语创作导入视频失败：\(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    private func refreshVideoPreviewFrame(isRear: Bool, seconds: Double) {
        let url = isRear ? studio.rearConfig.videoURL : studio.frontConfig.videoURL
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
                    if studio.rearConfig.videoURL == url {
                        studio.rearConfig.videoPreviewBlackout = false
                        studio.rearConfig.videoPreviewFrame = frame
                    }
                } else {
                    if studio.frontConfig.videoURL == url {
                        studio.frontConfig.videoPreviewBlackout = false
                        studio.frontConfig.videoPreviewFrame = frame
                    }
                }
            }
        }
    }

    private func refreshVideoPreviewFrameAtTimeline(isRear: Bool, elapsed: Double) {
        let cfg = isRear ? studio.rearConfig : studio.frontConfig
        guard let url = cfg.videoURL else { return }
        guard let sampleSec = LightStudioVideoTimeline.sampleTime(
            start: cfg.videoStartTime,
            elapsed: elapsed,
            sourceDuration: cfg.videoDuration,
            endBehavior: cfg.videoEndBehavior
        ) else {
            if isRear {
                studio.rearConfig.videoPreviewBlackout = true
            } else {
                studio.frontConfig.videoPreviewBlackout = true
            }
            return
        }
        Task.detached(priority: .utility) {
            let frame = LightStudioRenderer.extractVideoFrame(url: url, at: sampleSec)
            await MainActor.run {
                if isRear {
                    if studio.rearConfig.videoURL == url {
                        studio.rearConfig.videoPreviewBlackout = false
                        if let frame { studio.rearConfig.videoPreviewFrame = frame }
                    }
                } else {
                    if studio.frontConfig.videoURL == url {
                        studio.frontConfig.videoPreviewBlackout = false
                        if let frame { studio.frontConfig.videoPreviewFrame = frame }
                    }
                }
            }
        }
    }

    private func generateWorkPackage() {
        guard !isExporting else { return }
        isExporting = true
        exportProgress = 0
        studio.exportIsError = false
        studio.exportStatus = "正在生成前后整套作品…"
        studio.readyPackage = nil

        let name = studio.workName.trimmingCharacters(in: .whitespacesAndNewlines)
        let kind = studio.workKind
        let dur = studio.duration
        let f = studio.frontConfig
        let r = studio.rearConfig
        let signature = studio.currentDraftSignature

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
                        self.studio.exportStatus = msg
                    }
                }
                if studio.currentDraftSignature == signature {
                    let shareDir = FileManager.default.temporaryDirectory.appendingPathComponent("LightStudioExports", isDirectory: true)
                    try? FileManager.default.createDirectory(at: shareDir, withIntermediateDirectories: true)
                    let safeName = name.replacingOccurrences(of: "/", with: "_")
                    let shareURL = shareDir.appendingPathComponent("\(safeName)-edited-light.zip")
                    try? result.zipData.write(to: shareURL, options: .atomic)

                    studio.readyPackage = ReadyLightStudioPackage(
                        zipData: result.zipData,
                        kind: kind,
                        singleSide: result.singleSide,
                        workName: name,
                        duration: dur,
                        draftSignature: signature,
                        localShareURL: FileManager.default.fileExists(atPath: shareURL.path) ? shareURL : nil
                    )
                    studio.exportIsError = false
                    studio.exportStatus = "整套作品包（\(kind.title)）已生成，连接车机热点后点击「扫码发送到车机」或保存到文件。"
                } else {
                    studio.readyPackage = nil
                    studio.exportIsError = false
                    studio.exportStatus = "导出期间编辑内容已变更，请重新生成最新灯语包。"
                }
                store.appendLog("灯语创作打包完成：「\(name)」（\(kind.title)，\(result.zipData.count) 字节）")
            } catch {
                studio.exportIsError = true
                studio.exportStatus = error.localizedDescription
                store.appendLog("灯语创作导出失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func handleCarReceiveQR(_ rawCode: String) {
        guard let pkg = studio.activeReadyPackage else {
            studio.exportIsError = true
            studio.exportStatus = "灯语内容已修改，请先重新生成最新灯语包后再扫码发送。"
            return
        }
        guard let endpoint = LightStudioReceiveEndpoint.parse(qrString: rawCode) else {
            studio.exportIsError = true
            studio.exportStatus = LightStudioExportError.invalidQR.localizedDescription
            store.appendLog("灯语发送扫码失败：不是有效的车机「接收手机剪辑」二维码。", isError: true)
            return
        }
        sendPackage(pkg, to: endpoint)
    }

    private func handleCustomFontImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            if (error as NSError).code != NSUserCancelledError {
                studio.exportIsError = true
                studio.exportStatus = "选择字体失败：\(error.localizedDescription)"
            }
        case .success(let urls):
            guard let url = urls.first else { return }
            let isRear = (studio.editingSide == 1)
            Task {
                do {
                    let imported = try await Task.detached(priority: .userInitiated) {
                        try LightStudioCustomFontManager.importFont(from: url)
                    }.value
                    let refreshedList = await Task.detached(priority: .utility) {
                        LightStudioCustomFontManager.listImportedFonts()
                    }.value
                    await MainActor.run {
                        importedFonts = refreshedList
                        if isRear {
                            studio.rearConfig.customFontPath = imported.path
                            studio.rearConfig.customFontName = imported.displayName
                        } else {
                            studio.frontConfig.customFontPath = imported.path
                            studio.frontConfig.customFontName = imported.displayName
                        }
                        studio.exportIsError = false
                        studio.exportStatus = "已为\(isRear ? "后灯" : "前灯")应用自定义字体「\(imported.displayName)」。"
                        store.appendLog("灯语创作导入自定义字体：\(imported.displayName)（\(isRear ? "后灯" : "前灯")）")
                    }
                } catch {
                    await MainActor.run {
                        studio.exportIsError = true
                        studio.exportStatus = error.localizedDescription
                        store.appendLog("灯语创作导入字体失败：\(error.localizedDescription)", isError: true)
                    }
                }
            }
        }
    }

    private func sendPackage(_ pkg: ReadyLightStudioPackage, to endpoint: LightStudioReceiveEndpoint) {
        isTransferring = true
        studio.exportIsError = false
        studio.exportStatus = "已识别车机接收端 \(endpoint.host):\(endpoint.port)，正在校验…"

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
                        self.studio.exportStatus = stepText
                    }
                }
                studio.exportIsError = false
                studio.exportStatus = msg
                store.appendLog("灯语创作发送成功：「\(pkg.workName)」（\(pkg.kind.title)）")
            } catch {
                studio.exportIsError = true
                studio.exportStatus = error.localizedDescription
                store.appendLog("灯语创作发送失败：\(error.localizedDescription)", isError: true)
            }
        }
    }
}

/// Renders a dark physical LED diode matrix grille mask over the pixel preview so individual LED beads stand out realistically.
private struct LEDMatrixMaskOverlay: View {
    let pitch: CGFloat

    var body: some View {
        Canvas { context, size in
            let step = max(3.0, pitch)
            var path = Path()
            var x: CGFloat = 0
            while x <= size.width {
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
                x += step
            }
            var y: CGFloat = 0
            while y <= size.height {
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
                y += step
            }
            context.stroke(path, with: .color(.black.opacity(0.55)), lineWidth: 1.0)
        }
        .allowsHitTesting(false)
    }
}

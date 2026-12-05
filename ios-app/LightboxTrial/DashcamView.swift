import AVKit
import SwiftUI

struct DashcamView: View {
    @ObservedObject var store: AppSessionStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var showScanner = false
    @State private var manualAddress = ""
    @State private var showManualSheet = false
    @State private var selectedSourceFilter = "全部"
    @State private var searchText = ""
    @State private var previewVideo: DashcamVideoItem?
    @State private var isSelectionMode = false
    @State private var selectedVideoIds: Set<String> = []

    private var availableSources: [String] {
        var sources = ["全部"]
        for item in store.dashcamVideos {
            let label = item.localizedSource
            if !sources.contains(label) {
                sources.append(label)
            }
        }
        return sources
    }

    private var filteredVideos: [DashcamVideoItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.dashcamVideos.filter { item in
            let srcMatch = (selectedSourceFilter == "全部") || (item.localizedSource == selectedSourceFilter)
            let qMatch = q.isEmpty
                || item.name.localizedCaseInsensitiveContains(q)
                || item.localizedSource.localizedCaseInsensitiveContains(q)
                || item.cameraChannel.localizedCaseInsensitiveContains(q)
            return srcMatch && qMatch
        }
    }

    private struct VideoDateGroup: Identifiable {
        let id: String
        let title: String
        let videos: [DashcamVideoItem]
    }

    private static let dayHeaderFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy年MM月dd日"
        return df
    }()

    private var groupedVideos: [VideoDateGroup] {
        var order: [String] = []
        var map: [String: [DashcamVideoItem]] = [:]
        for video in filteredVideos {
            let key: String
            if let date = video.modifiedDate {
                if Calendar.current.isDateInToday(date) {
                    key = "今天"
                } else if Calendar.current.isDateInYesterday(date) {
                    key = "昨天"
                } else {
                    key = Self.dayHeaderFormatter.string(from: date)
                }
            } else {
                key = "未标注日期"
            }
            if map[key] == nil {
                order.append(key)
            }
            map[key, default: []].append(video)
        }
        return order.map { key in
            VideoDateGroup(id: key, title: key, videos: map[key] ?? [])
        }
    }

    private var selectedVideos: [DashcamVideoItem] {
        filteredVideos.filter { selectedVideoIds.contains($0.id) }
    }

    private var selectedTotalBytes: Int64 {
        selectedVideos.reduce(0) { $0 + max(0, $1.size) }
    }

    private var gridColumns: [GridItem] {
        if horizontalSizeClass == .regular {
            return [GridItem(.adaptive(minimum: 220, maximum: 300), spacing: 12)]
        }
        return [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10)
        ]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    connectionHeroCard

                    if let downloadingId = store.dashcamDownloadingId {
                        activeDownloadCard(downloadingId: downloadingId)
                    }

                    if store.dashcamEndpoint != nil {
                        gallerySection
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, (isSelectionMode && !selectedVideos.isEmpty) ? 92 : 28)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("行车记录仪")
            .searchable(text: $searchText, prompt: "搜索录像文件名、分类或视角")
            .refreshable {
                if store.dashcamEndpoint != nil {
                    store.refreshDashcamVideos()
                }
            }
            .toolbar {
                if store.dashcamEndpoint != nil && !filteredVideos.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(isSelectionMode ? "完成" : "批量选择") {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isSelectionMode.toggle()
                                if !isSelectionMode {
                                    selectedVideoIds.removeAll()
                                }
                            }
                        }
                        .disabled(store.dashcamDownloadingId != nil)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if isSelectionMode && !selectedVideos.isEmpty {
                    batchActionBar
                }
            }
            .onChange(of: store.dashcamVideos) { _ in
                if !availableSources.contains(selectedSourceFilter) {
                    selectedSourceFilter = "全部"
                }
                let validIds = Set(store.dashcamVideos.map(\.id))
                selectedVideoIds = selectedVideoIds.intersection(validIds)
            }
            .sheet(isPresented: $showScanner) {
                QRScannerSheet { code in
                    store.handleDashcamQRCode(code)
                }
            }
            .sheet(isPresented: $showManualSheet) {
                NavigationStack {
                    Form {
                        Section("输入车机记录仪局域网地址") {
                            TextField("例如 192.168.43.1:18080", text: $manualAddress)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            Text("仅支持私有局域网/车机热点 IPv4 地址（10.x / 172.16-31.x / 192.168.x）。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .navigationTitle("手动输入地址")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { showManualSheet = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("连接") {
                                store.connectDashcamManual(manualAddress)
                                showManualSheet = false
                            }
                        }
                    }
                }
            }
            .sheet(item: $previewVideo) { video in
                if let ep = store.dashcamEndpoint {
                    DashcamPlayerSheet(
                        endpoint: ep,
                        video: video,
                        isSaved: store.isDashcamVideoSaved(video),
                        onSave: {
                            previewVideo = nil
                            store.downloadDashcamVideo(video)
                        }
                    )
                }
            }
        }
    }

    // MARK: - Aurora Hero Header

    private var connectionHeroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                AuroraIconBadge(
                    systemImage: store.dashcamEndpoint == nil ? "video.badge.waveform" : "video.fill",
                    colors: store.dashcamEndpoint == nil
                        ? [AuroraPalette.cyan, AuroraPalette.electricBlue]
                        : [AuroraPalette.emerald, AuroraPalette.cyan],
                    size: 46,
                    cornerRadius: 14
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(store.dashcamEndpoint == nil ? "行车记录仪热点直连" : "记录仪画廊已就绪")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                        if store.dashcamEndpoint != nil {
                            AuroraStatusPill(text: "Range 续传", tint: AuroraPalette.emerald, showDot: true, darkSurface: true)
                        }
                    }
                    if let ep = store.dashcamEndpoint {
                        Text("\(ep.host):\(ep.port) · 局域网直连（已禁用蜂窝回退）")
                            .font(.caption.monospaced())
                            .foregroundStyle(.white.opacity(0.76))
                    } else {
                        Text("连接车机热点后，扫描 LIGHTBOX MAX → 手车互联 → 行车记录仪二维码")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }
                Spacer()
            }

            AuroraLightbarAccent()

            if let status = store.dashcamStatus {
                HStack(spacing: 6) {
                    Image(systemName: store.dashcamError == nil ? "info.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(store.dashcamError == nil ? AuroraPalette.cyan : AuroraPalette.amber)
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(store.dashcamError == nil ? .white.opacity(0.86) : AuroraPalette.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 10) {
                Button {
                    showScanner = true
                } label: {
                    Label("扫码连接", systemImage: "qrcode.viewfinder")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(AuroraPalette.buttonGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    manualAddress = store.dashcamEndpoint.map { "\($0.host):\($0.port)" } ?? ""
                    showManualSheet = true
                } label: {
                    Label("手动地址", systemImage: "keyboard")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                if store.dashcamEndpoint != nil {
                    Button {
                        store.refreshDashcamVideos()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isLoadingDashcam)
                }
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

    // MARK: - Active Download / Batch Card

    private func activeDownloadCard(downloadingId: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(
                    store.dashcamBatchTotal > 1
                        ? "批量保存到相册（\(store.dashcamBatchCompleted)/\(store.dashcamBatchTotal)）"
                        : "正在下载到系统相册",
                    systemImage: "arrow.down.circle.fill"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.teal)
                Spacer()
                Text("\(Int(store.dashcamDownloadProgress * 100))%")
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(.teal)
            }

            ProgressView(value: store.dashcamDownloadProgress)
                .tint(AuroraPalette.cyan)

            HStack {
                Text(store.dashcamDownloadStatus ?? "正在传输 \(downloadingId)…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
                Button("暂停", role: .destructive) {
                    store.cancelDashcamDownload()
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
            }
        }
        .padding(14)
        .auroraCard(cornerRadius: 18, accent: AuroraPalette.cyan)
    }

    // MARK: - Grouped Gallery Section

    private var gallerySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Source filter pills + quick batch helpers
            if availableSources.count > 1 || isSelectionMode {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(availableSources, id: \.self) { src in
                            let selected = selectedSourceFilter == src
                            Button {
                                selectedSourceFilter = src
                            } label: {
                                Text(src)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(selected ? .white : .primary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(
                                        selected ? AnyShapeStyle(AuroraPalette.buttonGradient) : AnyShapeStyle(Color(.secondarySystemGroupedBackground)),
                                        in: Capsule()
                                    )
                                    .overlay(
                                        Capsule().stroke(selected ? Color.clear : Color.primary.opacity(0.08), lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }

                        if isSelectionMode {
                            Button {
                                let unsaved = filteredVideos.filter { !store.isDashcamVideoSaved($0) }.map(\.id)
                                selectedVideoIds = Set(unsaved.isEmpty ? filteredVideos.map(\.id) : unsaved)
                            } label: {
                                Text("全选未保存")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.teal)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(Color.teal.opacity(0.14), in: Capsule())
                            }
                            .buttonStyle(.plain)

                            if !selectedVideoIds.isEmpty {
                                Button("清空已选") {
                                    selectedVideoIds.removeAll()
                                }
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            if store.isLoadingDashcam {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("正在从车机读取录像画廊…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(18)
                .auroraCard()
            } else if filteredVideos.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "film.stack")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("当前分类暂无录像文件")
                        .font(.headline)
                    Text("请确认车机端已打开记录仪传输页，下拉或点击右上角刷新。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(28)
                .auroraCard()
            } else {
                ForEach(groupedVideos) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(group.title)
                                .font(.subheadline.weight(.bold))
                            Spacer()
                            Text("\(group.videos.count) 段")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 4)

                        LazyVGrid(columns: gridColumns, spacing: 12) {
                            ForEach(group.videos) { video in
                                DashcamGalleryCard(
                                    video: video,
                                    isSaved: store.isDashcamVideoSaved(video),
                                    partialBytes: store.dashcamPartialBytes(for: video),
                                    isDownloading: store.dashcamDownloadingId == video.id,
                                    anyDownloading: store.dashcamDownloadingId != nil,
                                    isSelectionMode: isSelectionMode,
                                    isSelected: selectedVideoIds.contains(video.id),
                                    onTapCard: {
                                        if isSelectionMode {
                                            toggleSelection(video.id)
                                        } else {
                                            previewVideo = video
                                        }
                                    },
                                    onDownload: {
                                        store.downloadDashcamVideo(video)
                                    }
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    private var batchActionBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("已选 \(selectedVideos.count) 段录像")
                    .font(.subheadline.weight(.bold))
                Text("合计 \(ByteCountFormatter.string(fromByteCount: selectedTotalBytes, countStyle: .file)) · 自动断点续传")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                let batch = selectedVideos
                isSelectionMode = false
                selectedVideoIds.removeAll()
                store.downloadDashcamBatch(batch)
            } label: {
                Label("批量存相册", systemImage: "square.and.arrow.down.on.square.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(AuroraPalette.buttonGradient, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(store.dashcamDownloadingId != nil)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Divider()
        }
    }

    private func toggleSelection(_ id: String) {
        if selectedVideoIds.contains(id) {
            selectedVideoIds.remove(id)
        } else {
            selectedVideoIds.insert(id)
        }
    }
}

private struct DashcamGalleryCard: View {
    let video: DashcamVideoItem
    let isSaved: Bool
    let partialBytes: Int64
    let isDownloading: Bool
    let anyDownloading: Bool
    let isSelectionMode: Bool
    let isSelected: Bool
    let onTapCard: () -> Void
    let onDownload: () -> Void

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    private var channelAccent: Color {
        switch video.cameraChannel {
        case "前视": return AuroraPalette.cyan
        case "后视": return AuroraPalette.violet
        case "左侧": return AuroraPalette.electricBlue
        case "右侧": return AuroraPalette.amber
        case "车内": return AuroraPalette.emerald
        default: return .teal
        }
    }

    private var resumePercent: Int? {
        guard partialBytes > 0, video.size > 0, partialBytes < video.size else { return nil }
        return max(1, min(99, Int((Double(partialBytes) / Double(video.size)) * 100)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Visual filmstrip banner
            Button(action: onTapCard) {
                ZStack(alignment: .topLeading) {
                    LinearGradient(
                        colors: [
                            Color(red: 0.05, green: 0.12, blue: 0.19),
                            channelAccent.opacity(0.32)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .frame(height: 82)
                    .overlay {
                        Image(systemName: isSelectionMode ? (isSelected ? "checkmark.circle.fill" : "circle") : "play.circle.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(.white.opacity(isSelected ? 1.0 : 0.85))
                            .shadow(color: .black.opacity(0.4), radius: 6)
                    }

                    HStack {
                        Text(video.cameraChannel == "全部视角" ? video.localizedSource : video.cameraChannel)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(channelAccent.opacity(0.85), in: Capsule())

                        Spacer()

                        if isSaved {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.caption)
                                .foregroundStyle(AuroraPalette.emerald)
                                .padding(4)
                                .background(.black.opacity(0.45), in: Circle())
                        }
                    }
                    .padding(8)

                    VStack {
                        Spacer()
                        HStack {
                            Text(ByteCountFormatter.string(fromByteCount: video.size, countStyle: .file))
                                .font(.caption2.monospacedDigit().weight(.medium))
                                .foregroundStyle(.white.opacity(0.92))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.black.opacity(0.5), in: Capsule())
                            Spacer()
                            if let pct = resumePercent {
                                Text("断点 \(pct)%")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(AuroraPalette.amber, in: Capsule())
                            }
                        }
                        .padding(7)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 4) {
                Text(video.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 6) {
                    Text(video.localizedSource)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if let date = video.modifiedDate {
                        Text("· \(Self.timeFormatter.string(from: date))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if !isSelectionMode {
                Button(action: onDownload) {
                    HStack(spacing: 5) {
                        if isDownloading {
                            ProgressView()
                                .controlSize(.mini)
                            Text("传输中…")
                        } else if resumePercent != nil {
                            Image(systemName: "arrow.clockwise.circle.fill")
                            Text("断点续传")
                        } else {
                            Image(systemName: isSaved ? "arrow.down.circle" : "square.and.arrow.down")
                            Text(isSaved ? "再存一份" : "存相册")
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isDownloading || anyDownloading ? .secondary : (resumePercent != nil ? AuroraPalette.amber : .teal))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(
                        (resumePercent != nil ? AuroraPalette.amber : Color.teal).opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .disabled(anyDownloading)
            }
        }
        .padding(10)
        .auroraCard(cornerRadius: 16, accent: isSelected ? AuroraPalette.cyan : channelAccent)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(isSelected ? AuroraPalette.cyan : Color.clear, lineWidth: 2)
        )
    }
}

private struct DashcamPlayerSheet: View {
    let endpoint: DashcamLanEndpoint
    let video: DashcamVideoItem
    let isSaved: Bool
    let onSave: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var streamError: String?
    @State private var statusObservation: NSKeyValueObservation?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let streamError {
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.largeTitle)
                            .foregroundStyle(.orange)
                        Text("无法在线播放该车机录像")
                            .font(.headline)
                        Text(streamError)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let player {
                    VideoPlayer(player: player)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在缓冲车机视频流…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(video.name)
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                        Text("\(video.localizedSource) · \(ByteCountFormatter.string(fromByteCount: video.size, countStyle: .file))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        onSave()
                    } label: {
                        Label(isSaved ? "再存一份" : "存到相册", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                }
                .padding()
                .background(.ultraThinMaterial)
            }
            .navigationTitle("录像预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                if let asset = DashcamClient.shared.makePreviewAsset(endpoint: endpoint, video: video) {
                    let item = AVPlayerItem(asset: asset)
                    statusObservation = item.observe(\.status, options: [.new]) { observedItem, _ in
                        if observedItem.status == .failed {
                            let detail = observedItem.error?.localizedDescription ?? "请确认仍连接车机热点且车机记录仪传输页未关闭。"
                            Task { @MainActor in
                                self.streamError = detail
                            }
                        }
                    }
                    let avPlayer = AVPlayer(playerItem: item)
                    self.player = avPlayer
                    avPlayer.play()
                } else {
                    streamError = "无法构造车机录像播放地址。"
                }
            }
            .onDisappear {
                statusObservation?.invalidate()
                statusObservation = nil
                player?.pause()
                player = nil
            }
        }
    }
}

import AVKit
import SwiftUI

struct DashcamView: View {
    @ObservedObject var store: AppSessionStore
    @State private var showScanner = false
    @State private var manualAddress = ""
    @State private var showManualSheet = false
    @State private var selectedSourceFilter = "全部"
    @State private var searchText = ""
    @State private var previewVideo: DashcamVideoItem?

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

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            Image(systemName: store.dashcamEndpoint == nil ? "video.badge.waveform" : "video.fill")
                                .font(.title2)
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .background(store.dashcamEndpoint == nil ? Color.teal : Color.green, in: RoundedRectangle(cornerRadius: 12))

                            VStack(alignment: .leading, spacing: 4) {
                                Text(store.dashcamEndpoint == nil ? "行车记录仪热点直连" : "已识别记录仪地址")
                                    .font(.headline)
                                if let ep = store.dashcamEndpoint {
                                    Text("\(ep.host):\(ep.port)")
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text("连接车机热点后，扫描车机 LIGHTBOX MAX → 手车互联 → 行车记录仪二维码")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                        }

                        if let status = store.dashcamStatus {
                            Text(status)
                                .font(.caption)
                                .foregroundStyle(store.dashcamError == nil ? Color.secondary : Color.red)
                        }

                        HStack(spacing: 10) {
                            Button {
                                showScanner = true
                            } label: {
                                Label("扫码连接", systemImage: "qrcode.viewfinder")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.teal)

                            Button {
                                manualAddress = store.dashcamEndpoint.map { "\($0.host):\($0.port)" } ?? ""
                                showManualSheet = true
                            } label: {
                                Label("手动地址", systemImage: "keyboard")
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("热点传输通道（自动禁用蜂窝回退）")
                }

                if let downloadingId = store.dashcamDownloadingId {
                    Section("正在下载到系统相册") {
                        VStack(alignment: .leading, spacing: 8) {
                            ProgressView(value: store.dashcamDownloadProgress)
                            HStack {
                                Text(store.dashcamDownloadStatus ?? "正在传输 \(downloadingId)…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("取消", role: .destructive) {
                                    store.cancelDashcamDownload()
                                }
                                .font(.caption)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                if store.dashcamEndpoint != nil {
                    Section {
                        if availableSources.count > 1 {
                            Picker("分类筛选", selection: $selectedSourceFilter) {
                                ForEach(availableSources, id: \.self) { src in
                                    Text(src).tag(src)
                                }
                            }
                            .pickerStyle(.segmented)
                        }

                        if store.isLoadingDashcam {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("正在从车机读取视频列表…")
                                    .foregroundStyle(.secondary)
                            }
                        } else if filteredVideos.isEmpty {
                            Text("当前分类暂无录像文件，请确认车机端已打开记录仪传输页后点击刷新。")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(filteredVideos) { video in
                                DashcamVideoRow(
                                    video: video,
                                    isSaved: store.isDashcamVideoSaved(video),
                                    isDownloading: store.dashcamDownloadingId == video.id,
                                    anyDownloading: store.dashcamDownloadingId != nil,
                                    onPreview: { previewVideo = video },
                                    onDownload: { store.downloadDashcamVideo(video) }
                                )
                            }
                        }
                    } header: {
                        HStack {
                            Text("车机录像列表（\(filteredVideos.count)）")
                            Spacer()
                            Button {
                                store.refreshDashcamVideos()
                            } label: {
                                Label("刷新", systemImage: "arrow.clockwise")
                                    .font(.caption)
                            }
                            .disabled(store.isLoadingDashcam)
                        }
                    }
                }
            }
            .navigationTitle("行车记录仪")
            .searchable(text: $searchText, prompt: "搜索录像文件名、分类或视角")
            .onChange(of: store.dashcamVideos) { _ in
                if !availableSources.contains(selectedSourceFilter) {
                    selectedSourceFilter = "全部"
                }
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
}

private struct DashcamVideoRow: View {
    let video: DashcamVideoItem
    let isSaved: Bool
    let isDownloading: Bool
    let anyDownloading: Bool
    let onPreview: () -> Void
    let onDownload: () -> Void

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm:ss"
        return df
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(video.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    HStack(spacing: 8) {
                        Text(video.localizedSource)
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.teal.opacity(0.14), in: Capsule())
                            .foregroundStyle(.teal)
                        if video.cameraChannel != "全部视角" {
                            Text(video.cameraChannel)
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.indigo.opacity(0.14), in: Capsule())
                                .foregroundStyle(.indigo)
                        }
                        Text(ByteCountFormatter.string(fromByteCount: video.size, countStyle: .file))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let date = video.modifiedDate {
                            Text(Self.dateFormatter.string(from: date))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer()
                if isSaved {
                    Label("已保存", systemImage: "checkmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(.green)
                }
            }

            HStack(spacing: 10) {
                Button(action: onPreview) {
                    Label("在线预览", systemImage: "play.circle")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)

                Button(action: onDownload) {
                    if isDownloading {
                        Label("下载中…", systemImage: "arrow.down.circle")
                            .font(.caption.weight(.medium))
                    } else {
                        Label(isSaved ? "再次保存到相册" : "下载到相册", systemImage: "square.and.arrow.down")
                            .font(.caption.weight(.medium))
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .disabled(anyDownloading)
            }
        }
        .padding(.vertical, 4)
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

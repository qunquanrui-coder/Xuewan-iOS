import SwiftUI
import UIKit

final class CarMarketClient {
    static let shared = CarMarketClient()

    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 600
        return URLSession(configuration: config)
    }()

    func fetchCatalog() async throws -> (categories: [String], apps: [CarMarketApp]) {
        let endpoints = [
            "https://app.xuewan.uk/api/market/apps",
            "https://app.xuewan.uk/market-data.js"
        ]
        var lastError: Error?
        for rawURL in endpoints {
            guard let url = URL(string: rawURL) else { continue }
            do {
                var req = URLRequest(url: url)
                req.cachePolicy = .reloadIgnoringLocalCacheData
                let (data, resp) = try await session.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
                guard (200..<300).contains(code) else {
                    throw NSError(domain: "CarMarket", code: code, userInfo: [NSLocalizedDescriptionKey: "应用市场返回 HTTP \(code)"])
                }
                let parsed = CarMarketApp.parseCatalog(from: data)
                if !parsed.apps.isEmpty {
                    return parsed
                }
            } catch {
                lastError = error
            }
        }
        throw lastError ?? NSError(domain: "CarMarket", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法读取学玩车机应用市场目录"])
    }

    func resolvePackageDownload(packageId: Int) async throws -> (url: URL, isDirectAPK: Bool) {
        guard let url = URL(string: "https://app.xuewan.uk/api/market/packages/\(packageId)/download-url") else {
            throw NSError(domain: "CarMarket", code: -2, userInfo: [NSLocalizedDescriptionKey: "下载地址无效"])
        }
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code),
              let resolved = CarMarketApp.parseDownloadURL(from: data)
        else {
            throw NSError(domain: "CarMarket", code: code, userInfo: [NSLocalizedDescriptionKey: "未获取到有效下载地址（HTTP \(code)）"])
        }
        return resolved
    }

    func downloadDirectAPK(
        from url: URL,
        suggestedName: String,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws -> URL {
        let delegate = CarMarketDownloadDelegate(onProgress: onProgress)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 600
        let dlSession = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { dlSession.finishTasksAndInvalidate() }

        let tmpURL = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                let task = dlSession.downloadTask(with: url)
                if delegate.attach(continuation: continuation, task: task) {
                    task.resume()
                }
            }
        } onCancel: {
            delegate.cancel()
        }

        guard let baseCache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            try? FileManager.default.removeItem(at: tmpURL)
            throw NSError(domain: "CarMarket", code: -3, userInfo: [NSLocalizedDescriptionKey: "无法访问本机缓存目录"])
        }
        let cacheDir = baseCache.appendingPathComponent("CarMarketAPKs", isDirectory: true)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let safeName = suggestedName.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        let dest = cacheDir.appendingPathComponent(safeName.hasSuffix(".apk") ? safeName : "\(safeName).apk")
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmpURL, to: dest)
        return dest
    }
}

private final class CarMarketDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    let onProgress: @Sendable (Int64, Int64) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private weak var task: URLSessionDownloadTask?
    private var completed = false
    private var cancelled = false

    init(onProgress: @escaping @Sendable (Int64, Int64) -> Void) {
        self.onProgress = onProgress
    }

    func attach(continuation: CheckedContinuation<URL, Error>, task: URLSessionDownloadTask) -> Bool {
        lock.lock()
        if cancelled {
            completed = true
            lock.unlock()
            task.cancel()
            continuation.resume(throwing: CancellationError())
            return false
        }
        self.continuation = continuation
        self.task = task
        lock.unlock()
        return true
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let active = task
        let cont = completed ? nil : continuation
        if cont != nil {
            completed = true
            continuation = nil
        }
        lock.unlock()
        active?.cancel()
        cont?.resume(throwing: CancellationError())
    }

    private func resumeOnce(_ result: Result<URL, Error>) {
        lock.lock()
        guard !completed else {
            lock.unlock()
            return
        }
        completed = true
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(with: result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        onProgress(totalBytesWritten, max(totalBytesExpectedToWrite, totalBytesWritten))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            resumeOnce(.failure(NSError(domain: "CarMarket", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "下载 APK 失败（HTTP \(http.statusCode)）"])))
            return
        }
        let tempCopy = FileManager.default.temporaryDirectory.appendingPathComponent("market-\(UUID().uuidString).apk")
        do {
            try? FileManager.default.removeItem(at: tempCopy)
            try FileManager.default.moveItem(at: location, to: tempCopy)
            resumeOnce(.success(tempCopy))
        } catch {
            resumeOnce(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled {
                resumeOnce(.failure(CancellationError()))
            } else {
                resumeOnce(.failure(error))
            }
        }
    }
}

struct CarMarketView: View {
    @ObservedObject var store: AppSessionStore

    @State private var categories: [String] = []
    @State private var apps: [CarMarketApp] = []
    @State private var selectedCategory = "全部"
    @State private var searchText = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var selectedApp: CarMarketApp?

    private var filteredApps: [CarMarketApp] {
        apps.filter { app in
            let catMatch = (selectedCategory == "全部") || (app.category == selectedCategory)
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            let qMatch = q.isEmpty
                || app.name.localizedCaseInsensitiveContains(q)
                || app.description.localizedCaseInsensitiveContains(q)
                || app.category.localizedCaseInsensitiveContains(q)
            return catMatch && qMatch
        }
    }

    var body: some View {
        List {
            Section {
                if !categories.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(["全部"] + categories, id: \.self) { cat in
                                let selected = (selectedCategory == cat)
                                Button {
                                    selectedCategory = cat
                                } label: {
                                    Text(cat)
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(selected ? Color.teal : Color.secondary.opacity(0.14), in: Capsule())
                                        .foregroundStyle(selected ? Color.white : Color.primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                Button {
                    loadMarket()
                } label: {
                    HStack {
                        if isLoading {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text(isLoading ? "正在加载车机应用市场…" : "刷新应用市场目录（\(apps.count)）")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(isLoading)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(Color.red)
                }
            } footer: {
                Text("目录来自学玩官方车机应用市场（app.xuewan.uk）。下载 APK 到手机后，可通过「车机安装 → 导入本机 APK」一键 ADB 推给领克 900。")
            }

            Section("车机推荐应用（\(filteredApps.count)）") {
                if filteredApps.isEmpty && !isLoading {
                    Text("暂无匹配的车机应用，请点击上方按钮刷新。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredApps) { app in
                        Button {
                            selectedApp = app
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Group {
                                    if let iconURL = app.iconURL {
                                        AsyncImage(url: iconURL) { phase in
                                            if case .success(let image) = phase {
                                                image
                                                    .resizable()
                                                    .scaledToFill()
                                            } else {
                                                Image(systemName: iconName(for: app.category))
                                                    .font(.title3)
                                                    .foregroundStyle(.white)
                                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                                    .background(Color.teal.gradient)
                                            }
                                        }
                                    } else {
                                        Image(systemName: iconName(for: app.category))
                                            .font(.title3)
                                            .foregroundStyle(.white)
                                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                                            .background(Color.teal.gradient)
                                    }
                                }
                                .frame(width: 42, height: 42)
                                .clipShape(RoundedRectangle(cornerRadius: 10))

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(app.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        if !app.version.isEmpty {
                                            Text("v\(app.version)")
                                                .font(.caption2.monospacedDigit())
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.teal.opacity(0.14), in: Capsule())
                                                .foregroundStyle(.teal)
                                        }
                                    }
                                    Text(app.description)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                    HStack(spacing: 8) {
                                        Text(app.category)
                                            .font(.caption2)
                                            .foregroundStyle(.indigo)
                                        Text("\(app.packages.count) 个包名渠道")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .navigationTitle("车机应用市场")
        .searchable(text: $searchText, prompt: "搜索车机音乐、影视或工具")
        .refreshable {
            loadMarket()
            try? await Task.sleep(nanoseconds: 600_000_000)
        }
        .onAppear {
            if apps.isEmpty {
                loadMarket()
            }
        }
        .sheet(item: $selectedApp) { app in
            NavigationStack {
                CarMarketDetailSheet(store: store, app: app)
            }
        }
    }

    private func loadMarket() {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        Task {
            defer { isLoading = false }
            do {
                let result = try await CarMarketClient.shared.fetchCatalog()
                self.categories = result.categories
                self.apps = result.apps
                store.appendLog("车机应用市场加载成功：共 \(result.apps.count) 款应用。")
            } catch {
                self.errorMessage = error.localizedDescription
                store.appendLog("车机应用市场加载失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func iconName(for category: String) -> String {
        switch category {
        case "音乐": return "music.note"
        case "影视": return "tv.fill"
        case "浏览器": return "safari.fill"
        case "工具": return "wrench.and.screwdriver.fill"
        default: return "car.fill"
        }
    }
}

private struct CarMarketDetailSheet: View {
    @ObservedObject var store: AppSessionStore
    let app: CarMarketApp
    @Environment(\.dismiss) private var dismiss

    @State private var busyPackageId: Int?
    @State private var downloadProgress: Double = 0
    @State private var downloadTask: Task<Void, Never>?
    @State private var downloadedReadyForInstall = false
    @State private var statusText: String?
    @State private var statusIsError = false

    private var installedPackages: Set<String> {
        Set(store.carThirdPartyApps.filter(\.isInstalled).map(\.packageName))
    }

    var body: some View {
        List {
            Section("应用简介") {
                Text(app.description.isEmpty ? "暂无简介" : app.description)
                    .font(.subheadline)
                if !app.features.isEmpty {
                    ForEach(app.features, id: \.self) { feat in
                        Text("• \(feat)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                ForEach(app.packages) { pkg in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(pkg.name)
                                .font(.subheadline.weight(.semibold))
                            if pkg.isPrimary {
                                Text("推荐")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.teal.opacity(0.16), in: Capsule())
                                    .foregroundStyle(.teal)
                            }
                            if !pkg.packageName.isEmpty && installedPackages.contains(pkg.packageName) {
                                Text("车机已装")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.green.opacity(0.16), in: Capsule())
                                    .foregroundStyle(.green)
                            }
                            Spacer()
                            if busyPackageId == pkg.id {
                                Button("取消", role: .destructive) {
                                    downloadTask?.cancel()
                                }
                                .font(.caption)
                                .buttonStyle(.bordered)
                            } else {
                                Button {
                                    handlePackageTap(pkg)
                                } label: {
                                    Text("获取安装包")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.teal)
                                .disabled(busyPackageId != nil)
                            }
                        }
                        if !pkg.packageName.isEmpty {
                            Text(pkg.packageName)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        if pkg.apkSize > 0 || pkg.downloadCount > 0 {
                            HStack(spacing: 10) {
                                if pkg.apkSize > 0 {
                                    Text("大小：\(ByteCountFormatter.string(fromByteCount: pkg.apkSize, countStyle: .file))")
                                }
                                if pkg.downloadCount > 0 {
                                    Text("下载：\(pkg.downloadCount) 次")
                                }
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }
                        if !pkg.note.isEmpty {
                            Text(pkg.note)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                if busyPackageId != nil && downloadProgress > 0 {
                    ProgressView(value: downloadProgress)
                }

                if let statusText {
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(statusIsError ? Color.red : Color.teal)
                }

                if downloadedReadyForInstall && store.selectedAPKURL != nil && !store.isImportingAPK {
                    if store.connectedDeviceInfo != nil {
                        Button {
                            store.installSelectedAPK()
                            dismiss()
                        } label: {
                            Label("立即推送安装到当前车机", systemImage: "arrow.up.doc.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.teal)
                        .disabled(store.isInstalling)
                    } else {
                        Text("已就绪：连接车机热点并在「车机安装」页认证 ADB 后，即可一键推送安装。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("可用包名渠道（\(app.packages.count)）")
            } footer: {
                Text("若该渠道为网盘下载页，将自动在 Safari 打开；下载完 `.apk` 后在“文件”中点「共享 → 车机连接」，或进入「车机安装 → 导入本机 APK」即可推送给车机。")
            }
        }
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("关闭") {
                    downloadTask?.cancel()
                    dismiss()
                }
            }
        }
        .onDisappear {
            downloadTask?.cancel()
        }
    }

    private func handlePackageTap(_ pkg: CarMarketPackage) {
        downloadTask?.cancel()
        busyPackageId = pkg.id
        downloadProgress = 0
        downloadedReadyForInstall = false
        statusIsError = false
        statusText = "正在获取「\(pkg.name)」下载地址…"

        downloadTask = Task {
            defer {
                busyPackageId = nil
                downloadTask = nil
            }
            do {
                let resolved = try await CarMarketClient.shared.resolvePackageDownload(packageId: pkg.id)
                if resolved.isDirectAPK {
                    statusText = "正在下载 APK…"
                    let fileURL = try await CarMarketClient.shared.downloadDirectAPK(
                        from: resolved.url,
                        suggestedName: "\(app.name)-\(pkg.name).apk"
                    ) { written, total in
                        Task { @MainActor in
                            guard total > 0 else { return }
                            self.downloadProgress = Double(written) / Double(total)
                            self.statusText = String(
                                format: "正在下载：%.1f%%（%@ / %@）",
                                self.downloadProgress * 100,
                                ByteCountFormatter.string(fromByteCount: written, countStyle: .file),
                                ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
                            )
                        }
                    }
                    defer { try? FileManager.default.removeItem(at: fileURL) }
                    statusText = "下载完成，正在校验 SHA-256 并载入待装区…"
                    let fp = try await store.importCustomAPKAsync(from: fileURL)
                    downloadProgress = 1.0
                    downloadedReadyForInstall = true
                    statusIsError = false
                    statusText = "校验通过并已载入「车机安装」：\(fp.name)（SHA \(fp.sha256.prefix(12))…）"
                    store.appendLog("应用市场已下载并校验直链 APK：\(fp.name)（\(pkg.name)）")
                } else {
                    await MainActor.run {
                        UIApplication.shared.open(resolved.url)
                    }
                    statusIsError = false
                    statusText = "已在 Safari 打开网盘下载页；下载完成后在「车机安装」导入该 APK 即可推送车机。"
                    store.appendLog("应用市场已打开渠道下载页：\(app.name)（\(pkg.name)）")
                }
            } catch is CancellationError {
                statusIsError = false
                statusText = "已取消下载。"
                downloadProgress = 0
            } catch {
                statusIsError = true
                statusText = "获取失败：\(error.localizedDescription)"
                store.appendLog("应用市场获取下载失败：\(error.localizedDescription)", isError: true)
            }
        }
    }
}

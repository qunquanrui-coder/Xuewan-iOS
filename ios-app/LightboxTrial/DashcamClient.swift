import AVFoundation
import Foundation
import Photos

enum DashcamClientError: LocalizedError {
    case invalidEndpoint
    case invalidURL
    case httpError(Int)
    case sizeMismatch(expected: Int64, actual: Int64)
    case photoLibraryDenied
    case saveFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "记录仪地址无效，请扫描车机 LIGHTBOX MAX → 手车互联 → 行车记录仪中的二维码。"
        case .invalidURL:
            return "无法构造记录仪视频地址。"
        case .httpError(let code):
            return "车机记录仪返回错误（HTTP \(code)），请确认手机已连接车机热点且车机记录仪传输页处于开启状态。"
        case .sizeMismatch(let expected, let actual):
            let expStr = ByteCountFormatter.string(fromByteCount: expected, countStyle: .file)
            let actStr = ByteCountFormatter.string(fromByteCount: actual, countStyle: .file)
            return "录像文件完整性校验失败（车机应为 \(expStr)，实际下载 \(actStr)），请确认车机热点稳定后重试。"
        case .photoLibraryDenied:
            return "未获得相册写入权限，请在 iPhone「设置 → 车机连接 → 照片」中允许添加照片。"
        case .saveFailed(let detail):
            return "保存到系统相册失败：\(detail)"
        }
    }
}

final class DashcamClient: NSObject {
    static let shared = DashcamClient()

    private static let savedVideosKey = "dashcam_saved_video_keys_v1"

    /// Local-only URLSession that never falls back to cellular (critical on no-internet car hotspots).
    private lazy var lanSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.allowsCellularAccess = false
        config.allowsConstrainedNetworkAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 600
        return URLSession(configuration: config)
    }()

    func fetchVideos(endpoint: DashcamLanEndpoint) async throws -> [DashcamVideoItem] {
        guard let url = endpoint.filesListURL else {
            throw DashcamClientError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(DashcamLanEndpoint.clientHeaderValue, forHTTPHeaderField: DashcamLanEndpoint.clientHeaderName)
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let (data, response) = try await lanSession.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw DashcamClientError.httpError(-1)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw DashcamClientError.httpError(http.statusCode)
        }
        return try DashcamVideoItem.parseFilesResponse(data)
    }

    func makePreviewAsset(endpoint: DashcamLanEndpoint, video: DashcamVideoItem) -> AVURLAsset? {
        guard let url = endpoint.fileURL(videoId: video.id, download: false) else {
            return nil
        }
        let headers = [DashcamLanEndpoint.clientHeaderName: DashcamLanEndpoint.clientHeaderValue]
        return AVURLAsset(url: url, options: [
            "AVURLAssetHTTPHeaderFieldsKey": headers,
            AVURLAssetAllowsCellularAccessKey: false
        ])
    }

    func downloadAndSaveToPhotos(
        endpoint: DashcamLanEndpoint,
        video: DashcamVideoItem,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws {
        // 1. Check/request Photos add-only permission upfront before downloading large videos.
        let status = await requestPhotoAddPermission()
        guard status == .authorized || status == .limited else {
            throw DashcamClientError.photoLibraryDenied
        }

        guard let url = endpoint.fileURL(videoId: video.id, download: true) else {
            throw DashcamClientError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(DashcamLanEndpoint.clientHeaderValue, forHTTPHeaderField: DashcamLanEndpoint.clientHeaderName)
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let tempFileURL = try await streamDownload(request: request, expectedSize: video.size, suggestedName: video.name, onProgress: onProgress)
        defer { try? FileManager.default.removeItem(at: tempFileURL) }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: tempFileURL)
            }
            markVideoSaved(endpoint: endpoint, video: video)
        } catch {
            throw DashcamClientError.saveFailed(error.localizedDescription)
        }
    }

    func isVideoSaved(endpoint: DashcamLanEndpoint, video: DashcamVideoItem) -> Bool {
        let key = savedKey(endpoint: endpoint, video: video)
        let saved = Set(UserDefaults.standard.stringArray(forKey: Self.savedVideosKey) ?? [])
        return saved.contains(key)
    }

    private func markVideoSaved(endpoint: DashcamLanEndpoint, video: DashcamVideoItem) {
        let key = savedKey(endpoint: endpoint, video: video)
        var list = UserDefaults.standard.stringArray(forKey: Self.savedVideosKey) ?? []
        if !list.contains(key) {
            list.append(key)
            if list.count > 500 {
                list.removeFirst(list.count - 500)
            }
            UserDefaults.standard.set(list, forKey: Self.savedVideosKey)
        }
    }

    private func savedKey(endpoint: DashcamLanEndpoint, video: DashcamVideoItem) -> String {
        "\(endpoint.host):\(endpoint.port)/\(video.id)/\(video.size)/\(video.modifiedAt)"
    }

    private func requestPhotoAddPermission() async -> PHAuthorizationStatus {
        let current = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if current != .notDetermined {
            return current
        }
        return await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                continuation.resume(returning: status)
            }
        }
    }

    private func streamDownload(
        request: URLRequest,
        expectedSize: Int64,
        suggestedName: String,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws -> URL {
        let delegate = DashcamDownloadDelegate(
            expectedSize: expectedSize,
            suggestedName: suggestedName,
            onProgress: onProgress
        )
        let config = URLSessionConfiguration.ephemeral
        config.allowsCellularAccess = false
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 1200

        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = session.downloadTask(with: request)
                if delegate.attach(continuation: continuation, task: task) {
                    task.resume()
                }
            }
        } onCancel: {
            delegate.cancel()
        }
    }
}

private final class DashcamDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    let expectedSize: Int64
    let suggestedName: String
    let onProgress: @Sendable (Int64, Int64) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private weak var task: URLSessionDownloadTask?
    private let lock = NSLock()
    private var completed = false
    private var cancelled = false

    init(expectedSize: Int64, suggestedName: String, onProgress: @escaping @Sendable (Int64, Int64) -> Void) {
        self.expectedSize = expectedSize
        self.suggestedName = suggestedName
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
        let activeTask = task
        let cont = completed ? nil : continuation
        if cont != nil {
            completed = true
            continuation = nil
        }
        lock.unlock()
        activeTask?.cancel()
        cont?.resume(throwing: CancellationError())
    }

    private func resumeOnce(with result: Result<URL, Error>) {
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

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : expectedSize
        onProgress(totalBytesWritten, max(total, totalBytesWritten))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            resumeOnce(with: .failure(DashcamClientError.httpError(http.statusCode)))
            return
        }
        // Match Android 3.6.7: verify actual downloaded byte count against expected clip size before saving.
        let actualSize = (try? FileManager.default.attributesOfItem(atPath: location.path)[.size] as? NSNumber)?.int64Value ?? 0
        if expectedSize > 0 && actualSize != expectedSize {
            try? FileManager.default.removeItem(at: location)
            resumeOnce(with: .failure(DashcamClientError.sizeMismatch(expected: expectedSize, actual: actualSize)))
            return
        }
        let ext = URL(fileURLWithPath: suggestedName).pathExtension
        let safeExt = ext.isEmpty ? "mp4" : ext
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("dashcam-\(UUID().uuidString).\(safeExt)")
        do {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: location, to: dest)
            resumeOnce(with: .success(dest))
        } catch {
            resumeOnce(with: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                resumeOnce(with: .failure(CancellationError()))
            } else {
                resumeOnce(with: .failure(error))
            }
        }
    }
}

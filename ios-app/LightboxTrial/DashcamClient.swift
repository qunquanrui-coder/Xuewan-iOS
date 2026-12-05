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
            return "未获得相册写入权限，请在 iPhone「设置 → 领驭 900 → 照片」中允许添加照片。"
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

    private var partialCacheDirectory: URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DashcamPartial", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func partialFileURL(endpoint: DashcamLanEndpoint, video: DashcamVideoItem) -> URL {
        let filename = DashcamResumeHelper.safePartialFilename(
            host: endpoint.host,
            port: endpoint.port,
            videoId: video.id,
            size: video.size,
            modifiedAt: video.modifiedAt
        )
        return partialCacheDirectory.appendingPathComponent(filename)
    }

    func partialBytesDownloaded(endpoint: DashcamLanEndpoint, video: DashcamVideoItem) -> Int64 {
        let url = partialFileURL(endpoint: endpoint, video: video)
        guard FileManager.default.fileExists(atPath: url.path) else { return 0 }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        if video.size > 0 && bytes >= video.size {
            return video.size
        }
        return max(0, bytes)
    }

    func clearPartialCache(endpoint: DashcamLanEndpoint, video: DashcamVideoItem) {
        try? FileManager.default.removeItem(at: partialFileURL(endpoint: endpoint, video: video))
    }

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

    /// Downloads clip with HTTP `Range` resumable streaming support, validates exact byte size, and saves to iOS Photos.
    /// `onProgress` receives `(writtenBytes, totalBytes, resumedFromOffset)`.
    func downloadAndSaveToPhotos(
        endpoint: DashcamLanEndpoint,
        video: DashcamVideoItem,
        onProgress: @escaping @Sendable (Int64, Int64, Int64) -> Void
    ) async throws {
        // 1. Check/request Photos add-only permission upfront before downloading large videos.
        let status = await requestPhotoAddPermission()
        guard status == .authorized || status == .limited else {
            throw DashcamClientError.photoLibraryDenied
        }

        guard let url = endpoint.fileURL(videoId: video.id, download: true) else {
            throw DashcamClientError.invalidURL
        }

        let partURL = partialFileURL(endpoint: endpoint, video: video)
        let existingBytes = (try? FileManager.default.attributesOfItem(atPath: partURL.path)[.size] as? NSNumber)?.int64Value ?? 0

        // Fast-path: partial file already has exact expected size from a previous interrupted save.
        let finalTempURL: URL
        if video.size > 0 && existingBytes == video.size {
            onProgress(video.size, video.size, existingBytes)
            finalTempURL = try movePartialToPlayableTemp(partURL: partURL, suggestedName: video.name)
        } else {
            if video.size > 0 && existingBytes > video.size {
                try? FileManager.default.removeItem(at: partURL)
            }
            let resumeOffset = DashcamResumeHelper.resumeOffset(
                existingBytes: FileManager.default.fileExists(atPath: partURL.path) ? existingBytes : 0,
                expectedSize: video.size
            )

            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue(DashcamLanEndpoint.clientHeaderValue, forHTTPHeaderField: DashcamLanEndpoint.clientHeaderName)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            if let rangeHeader = DashcamResumeHelper.rangeHeaderValue(fromOffset: resumeOffset) {
                request.setValue(rangeHeader, forHTTPHeaderField: "Range")
            }

            finalTempURL = try await streamResumableDownload(
                request: request,
                partURL: partURL,
                requestedOffset: resumeOffset,
                expectedSize: video.size,
                suggestedName: video.name,
                onProgress: onProgress
            )
        }

        defer { try? FileManager.default.removeItem(at: finalTempURL) }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: finalTempURL)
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

    private func movePartialToPlayableTemp(partURL: URL, suggestedName: String) throws -> URL {
        let ext = URL(fileURLWithPath: suggestedName).pathExtension
        let safeExt = ext.isEmpty ? "mp4" : ext
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("dashcam-\(UUID().uuidString).\(safeExt)")
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: partURL, to: dest)
        return dest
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

    private func streamResumableDownload(
        request: URLRequest,
        partURL: URL,
        requestedOffset: Int64,
        expectedSize: Int64,
        suggestedName: String,
        onProgress: @escaping @Sendable (Int64, Int64, Int64) -> Void
    ) async throws -> URL {
        let delegate = DashcamRangeDownloadDelegate(
            partURL: partURL,
            requestedOffset: requestedOffset,
            expectedSize: expectedSize,
            suggestedName: suggestedName,
            onProgress: onProgress
        )
        let config = URLSessionConfiguration.ephemeral
        config.allowsCellularAccess = false
        config.allowsConstrainedNetworkAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 1200

        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = session.dataTask(with: request)
                if delegate.attach(continuation: continuation, task: task) {
                    task.resume()
                }
            }
        } onCancel: {
            delegate.cancel()
        }
    }
}

/// Streams HTTP `200`/`206` response chunks directly to disk (`FileHandle`) for low-RAM resumable downloads.
/// On interruption or cancellation, the partial `.part` file is intentionally preserved for automatic resume.
private final class DashcamRangeDownloadDelegate: NSObject, URLSessionDataDelegate {
    let partURL: URL
    let requestedOffset: Int64
    let expectedSize: Int64
    let suggestedName: String
    let onProgress: @Sendable (Int64, Int64, Int64) -> Void

    private var continuation: CheckedContinuation<URL, Error>?
    private weak var task: URLSessionDataTask?
    private let lock = NSLock()
    private var completed = false
    private var cancelled = false

    private var fileHandle: FileHandle?
    private var bytesWritten: Int64 = 0
    private var totalExpected: Int64 = 0
    private var activeResumedOffset: Int64 = 0
    private var lastProgressReportTime: CFAbsoluteTime = 0

    init(
        partURL: URL,
        requestedOffset: Int64,
        expectedSize: Int64,
        suggestedName: String,
        onProgress: @escaping @Sendable (Int64, Int64, Int64) -> Void
    ) {
        self.partURL = partURL
        self.requestedOffset = requestedOffset
        self.expectedSize = expectedSize
        self.suggestedName = suggestedName
        self.onProgress = onProgress
        self.totalExpected = expectedSize
    }

    func attach(continuation: CheckedContinuation<URL, Error>, task: URLSessionDataTask) -> Bool {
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
        closeHandleLocked()
        lock.unlock()
        activeTask?.cancel()
        cont?.resume(throwing: CancellationError())
    }

    private func closeHandleLocked() {
        if let fh = fileHandle {
            try? fh.synchronize()
            try? fh.close()
            fileHandle = nil
        }
    }

    private func resumeOnce(with result: Result<URL, Error>) {
        lock.lock()
        closeHandleLocked()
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
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            resumeOnce(with: .failure(DashcamClientError.httpError(-1)))
            return
        }

        let existing = (try? FileManager.default.attributesOfItem(atPath: partURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        let action = DashcamResumeHelper.resolveResponseAction(
            statusCode: http.statusCode,
            requestedOffset: requestedOffset,
            existingBytes: existing,
            expectedSize: expectedSize
        )

        lock.lock()
        switch action {
        case .append(let startOffset):
            do {
                let handle = try FileHandle(forWritingTo: partURL)
                try handle.seek(toOffset: UInt64(startOffset))
                fileHandle = handle
                bytesWritten = startOffset
                activeResumedOffset = startOffset
                if expectedSize > 0 {
                    totalExpected = expectedSize
                } else if response.expectedContentLength > 0 {
                    totalExpected = startOffset + response.expectedContentLength
                }
                lock.unlock()
                onProgress(bytesWritten, max(totalExpected, bytesWritten), activeResumedOffset)
                completionHandler(.allow)
            } catch {
                lock.unlock()
                completionHandler(.cancel)
                resumeOnce(with: .failure(error))
            }

        case .overwriteFromZero:
            do {
                try? FileManager.default.removeItem(at: partURL)
                FileManager.default.createFile(atPath: partURL.path, contents: nil)
                let handle = try FileHandle(forWritingTo: partURL)
                fileHandle = handle
                bytesWritten = 0
                activeResumedOffset = 0
                if expectedSize > 0 {
                    totalExpected = expectedSize
                } else if response.expectedContentLength > 0 {
                    totalExpected = response.expectedContentLength
                }
                lock.unlock()
                onProgress(0, max(totalExpected, 0), 0)
                completionHandler(.allow)
            } catch {
                lock.unlock()
                completionHandler(.cancel)
                resumeOnce(with: .failure(error))
            }

        case .alreadyComplete:
            lock.unlock()
            completionHandler(.cancel)
            finalizeCompletedFile()

        case .httpError(let code):
            lock.unlock()
            if code == 416 {
                try? FileManager.default.removeItem(at: partURL)
            }
            completionHandler(.cancel)
            resumeOnce(with: .failure(DashcamClientError.httpError(code)))
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        guard !completed, let handle = fileHandle else {
            lock.unlock()
            return
        }
        do {
            try handle.write(contentsOf: data)
            bytesWritten += Int64(data.count)
            let written = bytesWritten
            let total = max(totalExpected, written)
            let resumed = activeResumedOffset
            let now = CFAbsoluteTimeGetCurrent()
            let shouldReport = (now - lastProgressReportTime) >= 0.08 || written >= total
            if shouldReport {
                lastProgressReportTime = now
            }
            lock.unlock()
            if shouldReport {
                onProgress(written, total, resumed)
            }
        } catch {
            lock.unlock()
            dataTask.cancel()
            resumeOnce(with: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                resumeOnce(with: .failure(CancellationError()))
            } else {
                // Keep .part file intact so the next attempt resumes from bytesWritten!
                resumeOnce(with: .failure(error))
            }
            return
        }
        finalizeCompletedFile()
    }

    private func finalizeCompletedFile() {
        lock.lock()
        closeHandleLocked()
        lock.unlock()

        let actualSize = (try? FileManager.default.attributesOfItem(atPath: partURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        if expectedSize > 0 && actualSize != expectedSize {
            // If actualSize < expectedSize (unexpected EOF), keep partial cache for retry;
            // if oversized/corrupted, remove it cleanly.
            if actualSize > expectedSize {
                try? FileManager.default.removeItem(at: partURL)
            }
            resumeOnce(with: .failure(DashcamClientError.sizeMismatch(expected: expectedSize, actual: actualSize)))
            return
        }

        let ext = URL(fileURLWithPath: suggestedName).pathExtension
        let safeExt = ext.isEmpty ? "mp4" : ext
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("dashcam-\(UUID().uuidString).\(safeExt)")
        do {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: partURL, to: dest)
            resumeOnce(with: .success(dest))
        } catch {
            resumeOnce(with: .failure(error))
        }
    }
}

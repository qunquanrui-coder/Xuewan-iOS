import CryptoKit
import Foundation

struct CachedOfficialAPK: Equatable, Sendable {
    let kind: OfficialCarPackageKind
    let fileURL: URL
    let size: Int64
    let sha256: String
    let versionName: String
    let versionCode: Int
}

enum OfficialOTAClient {
    static let primaryBaseURL = "https://api.xuewan.uk"

    enum OTAError: LocalizedError {
        case badHTTPStatus(Int)
        case downloadSizeMismatch(expected: Int64, actual: Int64)
        case sha256Mismatch(expected: String, actual: String)
        case notValidAPKArchive

        var errorDescription: String? {
            switch self {
            case .badHTTPStatus(let code):
                return "官方接口返回 HTTP \(code)，请确认手机当前可访问公网（未连车机无网热点）。"
            case .downloadSizeMismatch(let expected, let actual):
                return "下载文件大小不匹配（预期 \(expected) 字节，实际 \(actual) 字节），请重试。"
            case .sha256Mismatch(let expected, let actual):
                return "文件 SHA-256 校验失败（预期 \(expected.prefix(12))…，实际 \(actual.prefix(12))…）。"
            case .notValidAPKArchive:
                return "下载内容不是有效的 APK/ZIP 文件。"
            }
        }
    }

    static func cacheDirectory(for kind: OfficialCarPackageKind) throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let dir = base.appendingPathComponent("OfficialAPKs/\(kind.rawValue)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func findCached(kind: OfficialCarPackageKind) -> CachedOfficialAPK? {
        guard let dir = try? cacheDirectory(for: kind),
              let entries = try? FileManager.default.contentsOfDirectory(
                  at: dir,
                  includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return nil
        }
        let apks = entries.filter { $0.pathExtension.lowercased() == "apk" }
        guard let file = apks.sorted(by: {
            let d1 = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let d2 = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return d1 > d2
        }).first else {
            return nil
        }
        let size = Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard size > 0 else { return nil }

        let metaURL = dir.appendingPathComponent("meta.json")
        var sha = file.deletingPathExtension().lastPathComponent.lowercased()
        var versionName = "已缓存"
        var versionCode = 0
        if let metaData = try? Data(contentsOf: metaURL),
           let obj = try? JSONSerialization.jsonObject(with: metaData) as? [String: Any] {
            if let s = obj["sha256"] as? String { sha = s }
            if let vn = obj["versionName"] as? String { versionName = vn }
            if let vc = obj["versionCode"] as? Int { versionCode = vc }
        }
        return CachedOfficialAPK(
            kind: kind,
            fileURL: file,
            size: size,
            sha256: sha,
            versionName: versionName,
            versionCode: versionCode
        )
    }

    static func deleteCached(kind: OfficialCarPackageKind) {
        guard let dir = try? cacheDirectory(for: kind) else { return }
        try? FileManager.default.removeItem(at: dir)
    }

    static func fetchMetadata(for kind: OfficialCarPackageKind) async throws -> OTAPackageMetadata {
        let url = URL(string: primaryBaseURL + kind.apiPath)!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "GET"
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw OTAError.badHTTPStatus(http.statusCode)
        }
        return try OTAPackageMetadata.parse(data: data, kind: kind)
    }

    static func downloadAndVerify(
        metadata: OTAPackageMetadata,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws -> CachedOfficialAPK {
        let dir = try cacheDirectory(for: metadata.kind)
        let targetURL = dir.appendingPathComponent("\(metadata.sha256).apk")

        // Reuse existing verified file if SHA-256 and size match.
        if FileManager.default.fileExists(atPath: targetURL.path),
           let existing = try? verifyAPKFile(targetURL, expectedSize: metadata.size, expectedSHA256: metadata.sha256) {
            saveMetadataRecord(metadata, in: dir)
            return CachedOfficialAPK(
                kind: metadata.kind,
                fileURL: targetURL,
                size: existing.size,
                sha256: existing.sha256,
                versionName: metadata.versionName,
                versionCode: metadata.versionCode
            )
        }

        let tempFile = try await StreamingDownloader.download(
            from: metadata.payloadURL,
            expectedBytes: metadata.size,
            onProgress: onProgress
        )
        defer { try? FileManager.default.removeItem(at: tempFile) }

        let verified = try verifyAPKFile(tempFile, expectedSize: metadata.size, expectedSHA256: metadata.sha256)

        // Clean out older cached versions for this component before saving the new one.
        if let oldFiles = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for old in oldFiles where old.pathExtension.lowercased() == "apk" {
                try? FileManager.default.removeItem(at: old)
            }
        }
        try FileManager.default.moveItem(at: tempFile, to: targetURL)
        saveMetadataRecord(metadata, in: dir)

        return CachedOfficialAPK(
            kind: metadata.kind,
            fileURL: targetURL,
            size: verified.size,
            sha256: verified.sha256,
            versionName: metadata.versionName,
            versionCode: metadata.versionCode
        )
    }

    private static func saveMetadataRecord(_ metadata: OTAPackageMetadata, in dir: URL) {
        let record: [String: Any] = [
            "packageName": metadata.packageName,
            "versionName": metadata.versionName,
            "versionCode": metadata.versionCode,
            "size": metadata.size,
            "sha256": metadata.sha256,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: record) {
            try? data.write(to: dir.appendingPathComponent("meta.json"), options: .atomic)
        }
    }

    private static func verifyAPKFile(
        _ url: URL,
        expectedSize: Int64,
        expectedSHA256: String
    ) throws -> (size: Int64, sha256: String) {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        guard let header = try handle.read(upToCount: 4),
              header == Data([0x50, 0x4b, 0x03, 0x04]) else {
            throw OTAError.notValidAPKArchive
        }

        var hasher = SHA256()
        hasher.update(data: header)
        var totalSize = Int64(header.count)

        while true {
            try Task.checkCancellation()
            let done: Bool = try autoreleasepool {
                guard let block = try handle.read(upToCount: 256 * 1024), !block.isEmpty else {
                    return true
                }
                hasher.update(data: block)
                totalSize += Int64(block.count)
                return false
            }
            if done { break }
        }

        guard totalSize == expectedSize else {
            throw OTAError.downloadSizeMismatch(expected: expectedSize, actual: totalSize)
        }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard digest == expectedSHA256.lowercased() else {
            throw OTAError.sha256Mismatch(expected: expectedSHA256, actual: digest)
        }
        return (totalSize, digest)
    }
}

private final class StreamingDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let expectedBytes: Int64
    private let onProgress: @Sendable (Int64, Int64) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private var session: URLSession?
    private let lock = NSLock()

    init(expectedBytes: Int64, onProgress: @escaping @Sendable (Int64, Int64) -> Void) {
        self.expectedBytes = expectedBytes
        self.onProgress = onProgress
    }

    static func download(
        from url: URL,
        expectedBytes: Int64,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws -> URL {
        let delegate = StreamingDownloader(expectedBytes: expectedBytes, onProgress: onProgress)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 600
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        delegate.session = session
        let task = session.downloadTask(with: url)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                delegate.lock.lock()
                delegate.continuation = cont
                delegate.lock.unlock()
                task.resume()
            }
        } onCancel: {
            task.cancel()
            session.invalidateAndCancel()
        }
    }

    private func finish(_ result: Result<URL, Error>) {
        lock.lock()
        let cont = continuation
        continuation = nil
        let activeSession = session
        session = nil
        lock.unlock()
        activeSession?.finishTasksAndInvalidate()
        cont?.resume(with: result)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : expectedBytes
        onProgress(totalBytesWritten, total)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            finish(.failure(OfficialOTAClient.OTAError.badHTTPStatus(http.statusCode)))
            return
        }
        let tempCopy = FileManager.default.temporaryDirectory
            .appendingPathComponent("ota-\(UUID().uuidString).apk")
        do {
            try FileManager.default.moveItem(at: location, to: tempCopy)
            finish(.success(tempCopy))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(.failure(error))
        }
    }
}

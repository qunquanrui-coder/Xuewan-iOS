import CryptoKit
import Foundation
import Vision

enum LocalInspection {
    enum InspectionError: LocalizedError {
        case notAnAPK, emptyImage, noQRCode

        var errorDescription: String? {
            switch self {
            case .notAnAPK: return "所选文件不是有效的 APK/ZIP 安装包（缺少 PK 文件头）。"
            case .emptyImage: return "无法读取选中的照片。"
            case .noQRCode: return "照片中没有识别到二维码。"
            }
        }
    }

    struct APKFingerprint: Sendable {
        let name: String
        let size: Int64
        let sha256: String
    }

    struct ImportedAPK: Sendable {
        let fingerprint: APKFingerprint
        let localCopyURL: URL
    }

    static func fingerprint(_ url: URL) throws -> APKFingerprint {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw InspectionError.notAnAPK
        }

        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let header = try file.read(upToCount: 4), header == Data([0x50, 0x4b, 0x03, 0x04]) else {
            throw InspectionError.notAnAPK
        }

        var sha = SHA256()
        sha.update(data: header)
        var size = Int64(header.count)
        while true {
            try Task.checkCancellation()
            let done: Bool = try autoreleasepool {
                guard let block = try file.read(upToCount: 256 * 1024), !block.isEmpty else {
                    return true
                }
                sha.update(data: block)
                size += Int64(block.count)
                return false
            }
            if done { break }
        }
        let digest = sha.finalize().map { String(format: "%02x", $0) }.joined()
        return APKFingerprint(name: url.lastPathComponent, size: size, sha256: digest)
    }

    /// Validates ZIP/APK header, computes SHA-256, and copies the file into the app sandbox so later ADB push never loses security-scoped access.
    static func importAndFingerprint(_ url: URL) throws -> ImportedAPK {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw InspectionError.notAnAPK
        }

        let reader = try FileHandle(forReadingFrom: url)
        defer { try? reader.close() }
        guard let header = try reader.read(upToCount: 4), header == Data([0x50, 0x4b, 0x03, 0x04]) else {
            throw InspectionError.notAnAPK
        }

        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let dir = base.appendingPathComponent("ImportedAPKs", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // Keep only the latest imported custom APK to avoid accumulating storage.
        if let existing = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for old in existing { try? FileManager.default.removeItem(at: old) }
        }

        var safeName = url.lastPathComponent
        if !safeName.lowercased().hasSuffix(".apk") {
            safeName += ".apk"
        }
        let destination = dir.appendingPathComponent(safeName)
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let writer = try FileHandle(forWritingTo: destination)
        defer { try? writer.close() }

        try writer.write(contentsOf: header)
        var sha = SHA256()
        sha.update(data: header)
        var size = Int64(header.count)

        while true {
            try Task.checkCancellation()
            let done: Bool = try autoreleasepool {
                guard let block = try reader.read(upToCount: 256 * 1024), !block.isEmpty else {
                    return true
                }
                try writer.write(contentsOf: block)
                sha.update(data: block)
                size += Int64(block.count)
                return false
            }
            if done { break }
        }
        let digest = sha.finalize().map { String(format: "%02x", $0) }.joined()
        return ImportedAPK(
            fingerprint: APKFingerprint(name: url.lastPathComponent, size: size, sha256: digest),
            localCopyURL: destination
        )
    }

    private static let folderMarkerName = "把APK放到这里.txt"

    /// Ensures the app's Documents directory contains a small marker file so iOS Files app always displays "我的 iPhone → 车机连接".
    static func ensureDocumentsFolderVisible() {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let marker = docs.appendingPathComponent(folderMarkerName)
        if !FileManager.default.fileExists(atPath: marker.path) {
            let text = "把任意车机 APK 文件拷入本文件夹后，回到「车机连接」App 点击刷新即可直接选用安装。\n"
            try? Data(text.utf8).write(to: marker, options: .atomic)
        }
    }

    /// Lists regular files placed directly inside the app's Documents folder ("我的 iPhone → 车机连接").
    static func listDocumentsFiles() -> [URL] {
        ensureDocumentsFolderVisible()
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let entries = try? FileManager.default.contentsOfDirectory(
                  at: docs,
                  includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return []
        }
        return entries.filter { url in
            guard url.lastPathComponent != folderMarkerName else { return false }
            return (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }.sorted { lhs, rhs in
            let d1 = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let d2 = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return d1 > d2
        }
    }

    static func qrText(in imageData: Data?) throws -> String {
        guard let imageData, !imageData.isEmpty else { throw InspectionError.emptyImage }
        let barcode = VNDetectBarcodesRequest()
        barcode.symbologies = [.qr]
        try VNImageRequestHandler(data: imageData, options: [:]).perform([barcode])
        guard let text = barcode.results?.compactMap(\.payloadStringValue).first else {
            throw InspectionError.noQRCode
        }
        return text
    }
}

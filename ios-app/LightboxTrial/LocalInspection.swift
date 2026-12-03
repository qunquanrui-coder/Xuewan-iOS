import CryptoKit
import Foundation
import Vision

enum LocalInspection {
    enum InspectionError: LocalizedError {
        case notAnAPK, emptyImage, noQRCode

        var errorDescription: String? {
            switch self {
            case .notAnAPK: return "请选择一个可读取的 APK 文件。"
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

    static func fingerprint(_ url: URL) throws -> APKFingerprint {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard url.pathExtension.lowercased() == "apk",
              try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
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
        while let block = try file.read(upToCount: 256 * 1024), !block.isEmpty {
            try Task.checkCancellation()
            sha.update(data: block)
            size += Int64(block.count)
        }
        let digest = sha.finalize().map { String(format: "%02x", $0) }.joined()
        return APKFingerprint(name: url.lastPathComponent, size: size, sha256: digest)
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

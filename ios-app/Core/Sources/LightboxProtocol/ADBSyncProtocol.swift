import Foundation

enum ADBSyncProtocol {
    static let maxDataChunkSize = 64 * 1024
    static let defaultFileMode: UInt32 = 0o100644 // Regular file 0644

    enum Status: Equatable, Sendable {
        case okay
        case fail(String)
        case incomplete
    }

    static func sendHeader(remotePath: String, mode: UInt32 = defaultFileMode) -> Data {
        let spec = Data("\(remotePath),\(mode)".utf8)
        return packet(id: "SEND", arg: UInt32(spec.count), payload: spec)
    }

    static func dataChunk(_ chunk: Data) -> Data {
        packet(id: "DATA", arg: UInt32(chunk.count), payload: chunk)
    }

    static func done(mtime: UInt32) -> Data {
        packet(id: "DONE", arg: mtime, payload: Data())
    }

    static func quit() -> Data {
        packet(id: "QUIT", arg: 0, payload: Data())
    }

    static func parseStatus(_ data: Data) -> Status {
        guard data.count >= 8 else { return .incomplete }
        let bytes = Array(data)
        let id = String(decoding: bytes[0..<4], as: UTF8.self)
        let length = Int(
            UInt32(bytes[4])
                | (UInt32(bytes[5]) << 8)
                | (UInt32(bytes[6]) << 16)
                | (UInt32(bytes[7]) << 24)
        )
        switch id {
        case "OKAY":
            return .okay
        case "FAIL":
            guard bytes.count >= 8 + length else { return .incomplete }
            let message = String(decoding: bytes[8..<(8 + length)], as: UTF8.self)
            return .fail(message)
        default:
            return .fail("收到未知的 sync 响应：\(id)")
        }
    }

    /// Produces a shell-safe remote path under `/data/local/tmp/` for APK upload and `pm install`.
    static func safeRemoteAPKPath(fileName: String) -> String {
        let base = URL(fileURLWithPath: fileName).lastPathComponent
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        var cleaned = String(base.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        while cleaned.hasPrefix(".") {
            cleaned.removeFirst()
        }
        if cleaned.isEmpty {
            cleaned = "upload.apk"
        }
        if !cleaned.lowercased().hasSuffix(".apk") {
            cleaned += ".apk"
        }
        if cleaned.count > 80 {
            cleaned = String(cleaned.suffix(80))
        }
        return "/data/local/tmp/xuewan_\(cleaned)"
    }

    private static func packet(id: String, arg: UInt32, payload: Data) -> Data {
        var data = Data(capacity: 8 + payload.count)
        data.append(contentsOf: id.utf8.prefix(4))
        var le = arg.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        data.append(payload)
        return data
    }
}

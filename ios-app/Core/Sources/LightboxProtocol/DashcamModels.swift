import Foundation

public struct DashcamLanEndpoint: Equatable, Hashable, Codable, Sendable {
    public static let clientHeaderName = "X-Lightbox-Client"
    public static let clientHeaderValue = "android-v1"

    public let host: String
    public let port: Int

    public init(host: String, port: Int) {
        self.host = host
        self.port = port
    }

    public var baseURLString: String {
        "http://\(host):\(port)"
    }

    public var filesListURL: URL? {
        URL(string: "\(baseURLString)/v1/files")
    }

    public func fileURL(videoId: String, download: Bool) -> URL? {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = videoId.addingPercentEncoding(withAllowedCharacters: allowed) ?? videoId
        let suffix = download ? "?download=1" : ""
        return URL(string: "\(baseURLString)/v1/file/\(encoded)\(suffix)")
    }

    /// Parses both official LIGHTBOX dashcam QR formats:
    /// 1) `lightbox://dashcam/connect?v=1&host=<private-ipv4>&port=<port>`
    /// 2) `http://<private-ipv4>:<port>/dashcam?v=1`
    public static func parse(qrString: String) -> DashcamLanEndpoint? {
        let trimmed = qrString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              components.user == nil,
              components.password == nil,
              components.fragment == nil,
              let scheme = components.scheme?.lowercased()
        else {
            return nil
        }

        let queryPairs = components.queryItems ?? []
        var queryMap: [String: String] = [:]
        for item in queryPairs {
            guard let value = item.value, queryMap[item.name] == nil else {
                return nil
            }
            queryMap[item.name] = value
        }

        let host: String
        let port: Int

        if scheme == "http" {
            guard components.path == "/dashcam",
                  queryMap == ["v": "1"],
                  let parsedHost = components.host,
                  let parsedPort = components.port
            else {
                return nil
            }
            host = parsedHost
            port = parsedPort
        } else if scheme == "lightbox" {
            guard components.host?.lowercased() == "dashcam",
                  components.path == "/connect",
                  components.port == nil,
                  Set(queryMap.keys) == Set(["v", "host", "port"]),
                  queryMap["v"] == "1",
                  let parsedHost = queryMap["host"],
                  let portString = queryMap["port"],
                  let parsedPort = Int(portString)
            else {
                return nil
            }
            host = parsedHost
            port = parsedPort
        } else {
            return nil
        }

        guard Self.isValidPrivateIPv4(host), (1...65535).contains(port) else {
            return nil
        }
        return DashcamLanEndpoint(host: host, port: port)
    }

    /// Allows manual entry of `host:port` or `http://host:port` on a private LAN/hotspot IP.
    public static func parseManual(_ raw: String, defaultPort: Int = 8080) -> DashcamLanEndpoint? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let fromQR = parse(qrString: trimmed) {
            return fromQR
        }
        let normalized = trimmed.contains("://") ? trimmed : "http://\(trimmed)"
        guard let components = URLComponents(string: normalized),
              let host = components.host
        else {
            return nil
        }
        let port = components.port ?? defaultPort
        guard isValidPrivateIPv4(host), (1...65535).contains(port) else {
            return nil
        }
        return DashcamLanEndpoint(host: host, port: port)
    }

    public static func isValidPrivateIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        var octets: [Int] = []
        octets.reserveCapacity(4)
        for part in parts {
            let str = String(part)
            guard !str.isEmpty, str.allSatisfy({ $0.isASCII && $0.isNumber }) else {
                return false
            }
            if str.count > 1 && str.hasPrefix("0") {
                return false
            }
            guard let value = Int(str), (0...255).contains(value) else {
                return false
            }
            octets.append(value)
        }
        if octets[0] == 10 { return true }
        if octets[0] == 192 && octets[1] == 168 { return true }
        if octets[0] == 172 && (16...31).contains(octets[1]) { return true }
        return false
    }
}

public struct DashcamVideoItem: Identifiable, Equatable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let size: Int64
    public let modifiedAt: Int64
    public let source: String

    public init(id: String, name: String, size: Int64, modifiedAt: Int64, source: String) {
        self.id = id
        self.name = name
        self.size = size
        self.modifiedAt = modifiedAt
        self.source = source
    }

    public var modifiedDate: Date? {
        guard modifiedAt > 0 else { return nil }
        let seconds = modifiedAt > 10_000_000_000 ? Double(modifiedAt) / 1000.0 : Double(modifiedAt)
        return Date(timeIntervalSince1970: seconds)
    }

    public var localizedSource: String {
        switch source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "loop", "normal", "cyclic", "driving": return "循环录像"
        case "event", "emergency", "locked", "lock", "collision", "impact", "sos": return "紧急事件"
        case "parking", "sentry", "guard", "park": return "哨兵驻车"
        case "manual", "capture", "photo", "snapshot": return "手动录制"
        default: return source
        }
    }

    public var cameraChannel: String {
        let lower = (name + " " + source).lowercased()
        if lower.contains("front") || lower.contains("_f_") || lower.hasSuffix("_f.mp4") || lower.contains("前") {
            return "前视"
        }
        if lower.contains("rear") || lower.contains("back") || lower.contains("_r_") || lower.hasSuffix("_r.mp4") || lower.contains("后") {
            return "后视"
        }
        if lower.contains("left") || lower.contains("_l_") || lower.hasSuffix("_l.mp4") || lower.contains("左") {
            return "左侧"
        }
        if lower.contains("right") || lower.contains("_ri_") || lower.contains("右") {
            return "右侧"
        }
        if lower.contains("cabin") || lower.contains("inner") || lower.contains("oms") || lower.contains("车内") {
            return "车内"
        }
        return "全部视角"
    }

    public static func isValidVideoId(_ id: String) -> Bool {
        guard (8...32).contains(id.count) else { return false }
        return id.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57)
                || (scalar.value >= 97 && scalar.value <= 102)
                || (scalar.value >= 65 && scalar.value <= 70)
        }
    }

    public static func parseFilesResponse(_ data: Data) throws -> [DashcamVideoItem] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(
                domain: "DashcamProtocol",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "车机记录仪返回的数据格式无效。"]
            )
        }
        guard let files = root["files"] as? [[String: Any]] else {
            return []
        }

        var items: [DashcamVideoItem] = []
        items.reserveCapacity(files.count)
        for entry in files {
            guard let id = entry["id"] as? String, isValidVideoId(id) else {
                continue
            }
            let rawName = (entry["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = String((rawName?.isEmpty == false ? rawName! : "录像.mp4").prefix(120))
            let size = (entry["size"] as? NSNumber)?.int64Value ?? 0
            let modifiedAt = (entry["modifiedAt"] as? NSNumber)?.int64Value ?? 0
            let rawSource = (entry["source"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let source = rawSource?.isEmpty == false ? rawSource! : "行车录像"
            items.append(DashcamVideoItem(id: id, name: name, size: size, modifiedAt: modifiedAt, source: source))
        }
        return items.sorted { $0.modifiedAt > $1.modifiedAt }
    }
}

/// Pure HTTP Range resumable download helpers (shared between app runtime and unit tests).
public enum DashcamResumeHelper {
    public enum ResponseAction: Equatable, Sendable {
        case append(startOffset: Int64)
        case overwriteFromZero
        case alreadyComplete
        case httpError(Int)
    }

    /// Computes safe resume byte offset from an existing partial cache file.
    public static func resumeOffset(existingBytes: Int64, expectedSize: Int64) -> Int64 {
        guard existingBytes > 0 else { return 0 }
        if expectedSize > 0 && existingBytes >= expectedSize {
            return 0
        }
        return existingBytes
    }

    /// Builds an RFC 9110 single-range header value (`bytes=<offset>-`) when resuming.
    public static func rangeHeaderValue(fromOffset offset: Int64) -> String? {
        guard offset > 0 else { return nil }
        return "bytes=\(offset)-"
    }

    /// Decides whether to append (206), restart from zero (200), complete (416 on exact size), or error.
    public static func resolveResponseAction(
        statusCode: Int,
        requestedOffset: Int64,
        existingBytes: Int64,
        expectedSize: Int64
    ) -> ResponseAction {
        if statusCode == 206 {
            return requestedOffset > 0 ? .append(startOffset: requestedOffset) : .overwriteFromZero
        }
        if statusCode == 200 {
            return .overwriteFromZero
        }
        if statusCode == 416 {
            if expectedSize > 0 && existingBytes == expectedSize {
                return .alreadyComplete
            }
            return .httpError(416)
        }
        if (200..<300).contains(statusCode) {
            return .overwriteFromZero
        }
        return .httpError(statusCode)
    }

    /// Deterministic safe filename for persisting interrupted partial clip downloads.
    public static func safePartialFilename(
        host: String,
        port: Int,
        videoId: String,
        size: Int64,
        modifiedAt: Int64
    ) -> String {
        let safeHost = host.replacingOccurrences(of: ".", with: "_")
        let safeId = videoId.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
        return "\(safeHost)_\(port)_\(safeId)_\(max(0, size))_\(max(0, modifiedAt)).part"
    }
}

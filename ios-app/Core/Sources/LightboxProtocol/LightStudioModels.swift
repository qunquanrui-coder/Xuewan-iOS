import Foundation

// MARK: - LightStudio Canvas & Mode Specifications (Lynk & Co 900)

public enum LightStudioCanvasSpec {
    /// Front interactive grille LED pixel dimensions (width x height, verified in Android U3/B4.java & S2.java)
    public static let frontWidth = 364
    public static let frontHeight = 28
    /// Rear interactive tail LED pixel dimensions (two 123x8 strips = 246x8)
    public static let rearWidth = 246
    public static let rearHeight = 8

    /// Car-compatible H.264 MP4 container dimensions & centered active strip heights (verified in Android U3/J.java & O2.java)
    public static let frontVideoWidth = 1040
    public static let frontVideoHeight = 256
    public static let frontVideoActiveHeight = 80
    public static let rearVideoWidth = 984
    public static let rearVideoHeight = 256
    public static let rearVideoActiveHeight = 32

    /// Supported dynamic clip durations in seconds (aligned with Android U3/A3.java)
    public static let supportedDurations: [Double] = [2.5, 5.0, 10.0, 20.0]
    public static let maxEntryBytes: Int = 31_457_280
    /// Custom font import size limit aligned with official Android 3.6.7 (10 MB)
    public static let maxCustomFontBytes: Int = 10 * 1024 * 1024
}

public enum LightStudioCustomFontValidation {
    public static let allowedExtensions: Set<String> = ["ttf", "otf"]

    /// Validates filename extension (.ttf / .otf) and size (<= 10 MB). Returns nil if valid.
    public static func validate(filename: String, byteCount: Int) -> String? {
        let ext = (filename as NSString).pathExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard allowedExtensions.contains(ext) else {
            return "仅支持导入 .ttf 或 .otf 格式字体文件。"
        }
        guard byteCount > 0 else {
            return "字体文件内容为空，无法导入。"
        }
        guard byteCount <= LightStudioCanvasSpec.maxCustomFontBytes else {
            return "字体文件超过 10 MB 上限，请选用体积更小的精简字体。"
        }
        return nil
    }

    /// Applies user-selected motion speed multiplier (`0.5x`...`2.5x`) and wraps progress cleanly into `[0, 1)`.
    public static func scaledProgress(_ progress: Double, motionSpeed: Double) -> Double {
        let clampedSpeed = min(2.5, max(0.5, motionSpeed))
        let raw = (progress * clampedSpeed).truncatingRemainder(dividingBy: 1.0)
        return raw < 0 ? raw + 1.0 : raw
    }
}

public enum LightStudioWorkKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case staticImage = "static"
    case dynamicVideo = "dynamic"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .staticImage: return "静态灯语"
        case .dynamicVideo: return "动态灯语"
        }
    }

    public var schemaVersion: Int {
        switch self {
        case .staticImage: return 2
        case .dynamicVideo: return 1
        }
    }
}

public enum LightStudioMotion: String, CaseIterable, Identifiable, Codable, Sendable {
    case still = "still"
    case scrollLeft = "scroll_left"
    case pulse = "pulse"
    case rainbow = "rainbow"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .still: return "静止居中"
        case .scrollLeft: return "左向滚动"
        case .pulse: return "呼吸闪烁"
        case .rainbow: return "霓虹流光"
        }
    }
}

public enum LightStudioVideoEndBehavior: String, CaseIterable, Identifiable, Codable, Sendable {
    case clampLastFrame = "clamp"
    case loopFromStart = "loop"
    case blackOut = "black"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .clampLastFrame: return "定格尾帧"
        case .loopFromStart: return "循环回绕"
        case .blackOut: return "截断黑屏"
        }
    }
}

public enum LightStudioVideoTimeline {
    /// Shared timeline sampler used by BOTH LightStudio live preview and MP4 export.
    /// Returns `nil` when `.blackOut` is selected and `start + elapsed` exceeds `sourceDuration`.
    public static func sampleTime(
        start: Double,
        elapsed: Double,
        sourceDuration: Double,
        endBehavior: LightStudioVideoEndBehavior
    ) -> Double? {
        let dur = max(0.05, sourceDuration)
        let safeStart = min(max(0, start), max(0, dur - 0.05))
        let raw = safeStart + max(0, elapsed)
        if raw < dur {
            return raw
        }
        switch endBehavior {
        case .clampLastFrame:
            return max(0, dur - 0.05)
        case .loopFromStart:
            return raw.truncatingRemainder(dividingBy: dur)
        case .blackOut:
            return nil
        }
    }
}

public struct LightStudioReceiveEndpoint: Equatable, Hashable, Sendable {
    public let baseURL: String
    public let host: String
    public let port: Int
    public let token: String
    public let supportsStatic: Bool
    public let supportsSingleSide: Bool

    public init(
        host: String,
        port: Int,
        token: String,
        supportsStatic: Bool = true,
        supportsSingleSide: Bool = false
    ) {
        self.host = host
        self.port = port
        self.baseURL = "http://\(host):\(port)"
        self.token = token
        self.supportsStatic = supportsStatic
        self.supportsSingleSide = supportsSingleSide
    }

    public var statusURL: URL? {
        URL(string: "\(baseURL)/status?token=\(token)")
    }

    public var uploadURL: URL? {
        URL(string: "\(baseURL)/upload?token=\(token)&name=edited-light.zip")
    }

    /// Parses the official car "接收手机剪辑" QR code:
    /// `http://<private-ipv4>:<1024..65535>/?kind=video-light-pair&v=1&token=<32 lowercase hex>[&static=1][&single_side=1]`
    public static func parse(qrString: String) -> LightStudioReceiveEndpoint? {
        let trimmed = qrString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "http",
              components.user == nil,
              components.password == nil,
              components.fragment == nil,
              components.path == "/",
              let host = components.host,
              DashcamLanEndpoint.isValidPrivateIPv4(host),
              let port = components.port,
              (1024...65535).contains(port)
        else {
            return nil
        }

        var queryMap: [String: String] = [:]
        for item in components.queryItems ?? [] {
            guard let val = item.value, queryMap[item.name] == nil else {
                return nil
            }
            queryMap[item.name] = val
        }

        guard queryMap["kind"] == "video-light-pair",
              queryMap["v"] == "1",
              let token = queryMap["token"],
              isValidToken(token)
        else {
            return nil
        }

        return LightStudioReceiveEndpoint(
            host: host,
            port: port,
            token: token.lowercased(),
            supportsStatic: queryMap["static"] == "1",
            supportsSingleSide: queryMap["single_side"] == "1"
        )
    }

    public static func isValidToken(_ token: String) -> Bool {
        guard token.count == 32 else { return false }
        return token.unicodeScalars.allSatisfy { s in
            (s.value >= 48 && s.value <= 57)
                || (s.value >= 97 && s.value <= 102)
                || (s.value >= 65 && s.value <= 70)
        }
    }

    public static func isValidWorkName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...20).contains(trimmed.count) else { return false }
        let forbidden: Set<String> = ["我的灯语", "未命名", "默认名称"]
        return !forbidden.contains(trimmed)
    }
}

public struct LightStudioManifest: Equatable, Sendable {
    public let kind: LightStudioWorkKind
    public let name: String
    public let seconds: Double
    public let frontSha256: String
    public let rearSha256: String
    public let singleSide: Bool

    public init(
        kind: LightStudioWorkKind,
        name: String,
        seconds: Double,
        frontSha256: String,
        rearSha256: String,
        singleSide: Bool
    ) {
        self.kind = kind
        self.name = name
        self.seconds = seconds
        self.frontSha256 = frontSha256
        self.rearSha256 = rearSha256
        self.singleSide = singleSide
    }

    public func encodeJSON() throws -> Data {
        var obj: [String: Any] = [
            "schema": kind.schemaVersion,
            "name": name.trimmingCharacters(in: .whitespacesAndNewlines),
            "seconds": kind == .staticImage ? 2.5 : seconds,
            "front_sha": frontSha256.lowercased(),
            "rear_sha": rearSha256.lowercased(),
            "single_side": singleSide
        ]
        if kind == .staticImage {
            obj["kind"] = "static"
        }
        return try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
    }
}

// MARK: - Pure-Swift Standard ZIP Archive Builder (Store Mode + IEEE CRC-32)

public enum MinimalZipArchive {
    public struct Entry: Sendable {
        public let filename: String
        public let data: Data

        public init(filename: String, data: Data) {
            self.filename = filename
            self.data = data
        }
    }

    public static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                if (crc & 1) != 0 {
                    crc = (crc >> 1) ^ 0xEDB8_8320
                } else {
                    crc >>= 1
                }
            }
        }
        return ~crc
    }

    /// Creates a standard ZIP file compatible with Android `java.util.zip.ZipFile`.
    public static func build(entries: [Entry]) -> Data {
        var archive = Data()
        var centralDirectory = Data()

        for entry in entries {
            let nameData = Data(entry.filename.utf8)
            let checksum = crc32(entry.data)
            let size = UInt32(entry.data.count)
            let localHeaderOffset = UInt32(archive.count)

            // Local file header (30 bytes + filename)
            archive.appendLE(UInt32(0x0403_4B50)) // signature
            archive.appendLE(UInt16(20))          // version needed (2.0)
            archive.appendLE(UInt16(0x0800))      // UTF-8 filename flag
            archive.appendLE(UInt16(0))           // compression method: store (0)
            archive.appendLE(UInt16(0))           // mod time
            archive.appendLE(UInt16(0x5821))      // mod date
            archive.appendLE(checksum)            // crc-32
            archive.appendLE(size)                // compressed size
            archive.appendLE(size)                // uncompressed size
            archive.appendLE(UInt16(nameData.count))
            archive.appendLE(UInt16(0))           // extra field length
            archive.append(nameData)
            archive.append(entry.data)

            // Central directory header (46 bytes + filename)
            centralDirectory.appendLE(UInt32(0x0201_4B50)) // signature
            centralDirectory.appendLE(UInt16(20))          // version made by
            centralDirectory.appendLE(UInt16(20))          // version needed
            centralDirectory.appendLE(UInt16(0x0800))      // UTF-8 flag
            centralDirectory.appendLE(UInt16(0))           // method: store
            centralDirectory.appendLE(UInt16(0))           // mod time
            centralDirectory.appendLE(UInt16(0x5821))      // mod date
            centralDirectory.appendLE(checksum)
            centralDirectory.appendLE(size)
            centralDirectory.appendLE(size)
            centralDirectory.appendLE(UInt16(nameData.count))
            centralDirectory.appendLE(UInt16(0))           // extra len
            centralDirectory.appendLE(UInt16(0))           // comment len
            centralDirectory.appendLE(UInt16(0))           // disk number
            centralDirectory.appendLE(UInt16(0))           // internal attrs
            centralDirectory.appendLE(UInt32(0))           // external attrs
            centralDirectory.appendLE(localHeaderOffset)
            centralDirectory.append(nameData)
        }

        let cdOffset = UInt32(archive.count)
        let cdSize = UInt32(centralDirectory.count)
        archive.append(centralDirectory)

        // End of central directory record (22 bytes)
        archive.appendLE(UInt32(0x0605_4B50))
        archive.appendLE(UInt16(0))                  // disk number
        archive.appendLE(UInt16(0))                  // cd start disk
        archive.appendLE(UInt16(entries.count))      // entries on disk
        archive.appendLE(UInt16(entries.count))      // total entries
        archive.appendLE(cdSize)
        archive.appendLE(cdOffset)
        archive.appendLE(UInt16(0))                  // comment length

        return archive
    }
}

private extension Data {
    mutating func appendLE(_ value: UInt16) {
        var v = value.littleEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }

    mutating func appendLE(_ value: UInt32) {
        var v = value.littleEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }
}

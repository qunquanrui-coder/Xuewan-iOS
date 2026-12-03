import Foundation

enum OfficialCarPackageKind: String, CaseIterable, Identifiable, Sendable {
    case lightboxMax = "lightbox"
    case lightboxRear = "lightbox-rear"
    case lightboxWallpaper = "lightbox-wallpaper"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lightboxMax: return "LIGHTBOX MAX（中控主程序）"
        case .lightboxRear: return "LIGHTBOX 后排吸顶屏"
        case .lightboxWallpaper: return "LIGHTBOX 壁纸组件"
        }
    }

    var subtitle: String {
        switch self {
        case .lightboxMax: return "默认安装到中控空间（user 12），安装后可自动补开悬浮窗权限"
        case .lightboxRear: return "适用于领克 900 后排娱乐屏（user 100）"
        case .lightboxWallpaper: return "配合 LIGHTBOX MAX 使用的壁纸组件（user 12）"
        }
    }

    var expectedPackageName: String {
        switch self {
        case .lightboxMax: return "uk.xuewan.lightbox"
        case .lightboxRear: return "uk.xuewan.lightbox.rear"
        case .lightboxWallpaper: return "uk.xuewan.lightbox.wallpaper"
        }
    }

    var apiPath: String {
        "/api/ota/installer/\(rawValue)"
    }

    var defaultTargetUserId: Int {
        switch self {
        case .lightboxMax, .lightboxWallpaper: return 12
        case .lightboxRear: return 100
        }
    }
}

struct OTAPackageMetadata: Equatable, Sendable {
    enum ParseError: LocalizedError, Equatable {
        case invalidJSON
        case packageNameMismatch(expected: String, actual: String)
        case invalidPayloadURL
        case invalidSize
        case invalidSHA256

        var errorDescription: String? {
            switch self {
            case .invalidJSON: return "官方接口返回的 JSON 格式异常。"
            case .packageNameMismatch(let expected, let actual): return "包名不匹配：预期 \(expected)，实际 \(actual)。"
            case .invalidPayloadURL: return "官方接口未返回有效的 HTTPS 下载地址。"
            case .invalidSize: return "安装包大小字段无效。"
            case .invalidSHA256: return "安装包 SHA-256 字段格式无效。"
            }
        }
    }

    let kind: OfficialCarPackageKind
    let packageName: String
    let versionName: String
    let versionCode: Int
    let payloadURL: URL
    let size: Int64
    let sha256: String
    let expiresIn: Int

    static func parse(data: Data, kind: OfficialCarPackageKind) throws -> OTAPackageMetadata {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ParseError.invalidJSON
        }
        let pkg = (json["packageName"] as? String)
            ?? (json["package_name"] as? String)
            ?? kind.expectedPackageName
        guard pkg == kind.expectedPackageName else {
            throw ParseError.packageNameMismatch(expected: kind.expectedPackageName, actual: pkg)
        }
        let versionName = (json["versionName"] as? String)
            ?? (json["version"] as? String)
            ?? "最新版"
        let versionCode = (json["versionCode"] as? Int)
            ?? (json["version_code"] as? Int)
            ?? 0
        guard let urlString = (json["payloadUrl"] as? String) ?? (json["payload_url"] as? String),
              let url = URL(string: urlString),
              url.scheme?.lowercased() == "https",
              url.host != nil else {
            throw ParseError.invalidPayloadURL
        }
        let size: Int64
        if let n = json["size"] as? NSNumber {
            size = n.int64Value
        } else {
            throw ParseError.invalidSize
        }
        guard size > 0 else {
            throw ParseError.invalidSize
        }
        guard let rawSha = json["sha256"] as? String else {
            throw ParseError.invalidSHA256
        }
        let normalizedSha = rawSha.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hexSet = CharacterSet(charactersIn: "0123456789abcdef")
        guard normalizedSha.count == 64,
              normalizedSha.unicodeScalars.allSatisfy({ hexSet.contains($0) }) else {
            throw ParseError.invalidSHA256
        }
        let expiresIn = (json["expiresIn"] as? Int) ?? 3600
        return OTAPackageMetadata(
            kind: kind,
            packageName: pkg,
            versionName: versionName,
            versionCode: versionCode,
            payloadURL: url,
            size: size,
            sha256: normalizedSha,
            expiresIn: expiresIn
        )
    }
}

struct AndroidUserProfile: Identifiable, Equatable, Hashable, Sendable {
    let id: Int
    let name: String
    let isRunning: Bool

    var displayLabel: String {
        let spaceTag: String
        switch id {
        case 0: spaceTag = "系统主空间"
        case 12: spaceTag = "中控屏"
        case 13: spaceTag = "副驾屏"
        case 100: spaceTag = "后排娱乐屏"
        default: spaceTag = name.isEmpty ? "用户空间" : name
        }
        return "user \(id) · \(spaceTag)\(isRunning ? " (运行中)" : "")"
    }
}

enum ADBUserProfileParser {
    /// Parses lines like `UserInfo{12:Owner:13} running` from `pm list users`.
    static func parse(_ output: String) -> [AndroidUserProfile] {
        var results: [AndroidUserProfile] = []
        var seen = Set<Int>()
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard let openBrace = line.firstIndex(of: "{"),
                  let closeBrace = line.firstIndex(of: "}"),
                  openBrace < closeBrace else {
                continue
            }
            let inner = line[line.index(after: openBrace)..<closeBrace]
            let parts = inner.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count >= 2, let userId = Int(parts[0]), !seen.contains(userId) else {
                continue
            }
            seen.insert(userId)
            let name = String(parts[1])
            let trailing = line[line.index(after: closeBrace)...].lowercased()
            let running = trailing.contains("running")
            results.append(AndroidUserProfile(id: userId, name: name, isRunning: running))
        }
        return results.sorted { $0.id < $1.id }
    }
}

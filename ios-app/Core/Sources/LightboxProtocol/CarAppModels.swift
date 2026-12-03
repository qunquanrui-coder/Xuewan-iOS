import Foundation

public struct CarInstalledApp: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { packageName }

    public let packageName: String
    public let displayName: String
    public let isInstalled: Bool
    public let versionName: String?
    public let versionCode: Int?

    public init(
        packageName: String,
        displayName: String,
        isInstalled: Bool,
        versionName: String? = nil,
        versionCode: Int? = nil
    ) {
        self.packageName = packageName
        self.displayName = displayName
        self.isInstalled = isInstalled
        self.versionName = versionName
        self.versionCode = versionCode
    }

    public var isLightboxFamily: Bool {
        packageName == "uk.xuewan.lightbox"
            || packageName == "uk.xuewan.lightbox.rear"
            || packageName == "uk.xuewan.lightbox.wallpaper"
    }
}

public struct CarMaintenanceStatus: Equatable, Sendable {
    public static let hudServiceComponent = "uk.xuewan.lightbox/com.test.lightbox.HudNotificationService"

    public let userId: Int
    public let lightboxInstalled: Bool
    public let lightboxVersionName: String?
    public let lightboxVersionCode: Int?
    public let rearInstalled: Bool
    public let rearVersionName: String?
    public let wallpaperInstalled: Bool
    public let wallpaperVersionName: String?
    public let lightboxOverlayAllowed: Bool
    public let rearOverlayAllowed: Bool
    public let hudAccessibilityDeclared: Bool
    public let hudAccessibilityEnabled: Bool
    public let accessibilityMasterEnabled: Bool
    public let enabledAccessibilityServices: [String]

    public init(
        userId: Int,
        lightboxInstalled: Bool,
        lightboxVersionName: String?,
        lightboxVersionCode: Int?,
        rearInstalled: Bool,
        rearVersionName: String?,
        wallpaperInstalled: Bool,
        wallpaperVersionName: String?,
        lightboxOverlayAllowed: Bool,
        rearOverlayAllowed: Bool,
        hudAccessibilityDeclared: Bool,
        hudAccessibilityEnabled: Bool,
        accessibilityMasterEnabled: Bool,
        enabledAccessibilityServices: [String]
    ) {
        self.userId = userId
        self.lightboxInstalled = lightboxInstalled
        self.lightboxVersionName = lightboxVersionName
        self.lightboxVersionCode = lightboxVersionCode
        self.rearInstalled = rearInstalled
        self.rearVersionName = rearVersionName
        self.wallpaperInstalled = wallpaperInstalled
        self.wallpaperVersionName = wallpaperVersionName
        self.lightboxOverlayAllowed = lightboxOverlayAllowed
        self.rearOverlayAllowed = rearOverlayAllowed
        self.hudAccessibilityDeclared = hudAccessibilityDeclared
        self.hudAccessibilityEnabled = hudAccessibilityEnabled
        self.accessibilityMasterEnabled = accessibilityMasterEnabled
        self.enabledAccessibilityServices = enabledAccessibilityServices
    }
}

public enum CarAppParser {
    public static func isSafePackageName(_ packageName: String) -> Bool {
        guard packageName.contains("."), (3...160).contains(packageName.count) else {
            return false
        }
        return packageName.unicodeScalars.allSatisfy { s in
            (s.value >= 48 && s.value <= 57) ||
            (s.value >= 65 && s.value <= 90) ||
            (s.value >= 97 && s.value <= 122) ||
            s.value == 46 || s.value == 95
        }
    }

    public static func friendlyAppName(for packageName: String) -> String {
        switch packageName {
        case "uk.xuewan.lightbox":
            return "LIGHTBOX MAX（中控主程序）"
        case "uk.xuewan.lightbox.rear":
            return "LIGHTBOX 吸顶屏（后排）"
        case "uk.xuewan.lightbox.wallpaper":
            return "LIGHTBOX 壁纸"
        case "com.tencent.mm":
            return "微信"
        case "com.autonavi.amapauto":
            return "高德地图车机版"
        case "com.netease.cloudmusic", "com.netease.cloudmusic.iot":
            return "网易云音乐"
        case "com.tencent.qqmusiccar", "com.tencent.qqmusic":
            return "QQ 音乐"
        case "tv.danmaku.bili", "com.xiaodianshi.tv.yst":
            return "哔哩哔哩"
        default:
            let parts = packageName.split(separator: ".")
            if let last = parts.last, !last.isEmpty {
                return String(last)
            }
            return packageName
        }
    }

    public static func parsePackageList(_ output: String) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("package:") else { continue }
            let pkg = String(line.dropFirst("package:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard isSafePackageName(pkg), seen.insert(pkg).inserted else { continue }
            result.append(pkg)
        }
        return result.sorted()
    }

    public static func mergeThirdPartyPackages(
        installedOutput: String,
        includingUninstalledOutput: String
    ) -> [CarInstalledApp] {
        let installedSet = Set(parsePackageList(installedOutput))
        let allSet = installedSet.union(parsePackageList(includingUninstalledOutput))

        return allSet.map { pkg in
            CarInstalledApp(
                packageName: pkg,
                displayName: friendlyAppName(for: pkg),
                isInstalled: installedSet.contains(pkg)
            )
        }.sorted { lhs, rhs in
            if lhs.isLightboxFamily != rhs.isLightboxFamily {
                return lhs.isLightboxFamily && !rhs.isLightboxFamily
            }
            if lhs.isInstalled != rhs.isInstalled {
                return lhs.isInstalled && !rhs.isInstalled
            }
            return lhs.packageName.localizedCaseInsensitiveCompare(rhs.packageName) == .orderedAscending
        }
    }

    public static func parseDumpsysVersion(_ output: String) -> (versionName: String?, versionCode: Int?) {
        var versionName: String?
        var versionCode: Int?
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if versionCode == nil, let range = line.range(of: "versionCode=") {
                let tail = line[range.upperBound...]
                let digits = tail.prefix(while: { $0.isNumber })
                if let parsed = Int(digits) {
                    versionCode = parsed
                }
            }
            if versionName == nil, let range = line.range(of: "versionName=") {
                let tail = line[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                if !tail.isEmpty {
                    versionName = tail
                }
            }
            if versionName != nil && versionCode != nil {
                break
            }
        }
        return (versionName, versionCode)
    }

    public static func parseAppOpsAllowed(_ output: String) -> Bool {
        let lower = output.lowercased()
        return lower.contains("system_alert_window") && lower.contains("allow")
    }

    public static func parseEnabledAccessibilityServices(_ output: String) -> [String] {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.lowercased() == "null" {
            return []
        }
        var seen: Set<String> = []
        var items: [String] = []
        for piece in trimmed.split(separator: ":") {
            let token = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty, token.lowercased() != "null", seen.insert(token).inserted else {
                continue
            }
            items.append(token)
        }
        return items
    }

    public static func buildAdditiveAccessibilityServices(existing: [String], adding service: String) -> String {
        var list = existing
        if !list.contains(service) {
            list.append(service)
        }
        return list.joined(separator: ":")
    }
}

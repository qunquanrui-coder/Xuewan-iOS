import Foundation

// MARK: - Xuewan Car App Market Models (`https://app.xuewan.uk/api/market/apps`)

public struct CarMarketPackage: Identifiable, Equatable, Hashable, Sendable {
    public let id: Int
    public let name: String
    public let packageName: String
    public let note: String
    public let apkSize: Int64
    public let downloadCount: Int
    public let isPrimary: Bool

    public init(
        id: Int,
        name: String,
        packageName: String,
        note: String,
        apkSize: Int64,
        downloadCount: Int,
        isPrimary: Bool
    ) {
        self.id = id
        self.name = name
        self.packageName = packageName
        self.note = note
        self.apkSize = apkSize
        self.downloadCount = downloadCount
        self.isPrimary = isPrimary
    }

    public static func parse(from dict: [String: Any]) -> CarMarketPackage? {
        guard let id = (dict["id"] as? NSNumber)?.intValue, id > 0 else { return nil }
        let name = ((dict["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let pkg = ((dict["package_name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let note = ((dict["note"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let size = (dict["apk_size"] as? NSNumber)?.int64Value ?? 0
        let count = (dict["download_count"] as? NSNumber)?.intValue ?? 0
        let primary = (dict["is_primary"] as? Bool) ?? false
        return CarMarketPackage(
            id: id,
            name: name,
            packageName: pkg,
            note: note,
            apkSize: size,
            downloadCount: count,
            isPrimary: primary
        )
    }
}

public struct CarMarketApp: Identifiable, Equatable, Hashable, Sendable {
    public let id: Int
    public let name: String
    public let category: String
    public let version: String
    public let description: String
    public let features: [String]
    public let iconURL: URL?
    public let downloadCount: Int
    public let packages: [CarMarketPackage]

    public init(
        id: Int,
        name: String,
        category: String,
        version: String,
        description: String,
        features: [String],
        iconURL: URL?,
        downloadCount: Int,
        packages: [CarMarketPackage]
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.version = version
        self.description = description
        self.features = features
        self.iconURL = iconURL
        self.downloadCount = downloadCount
        self.packages = packages
    }

    public static func parseCatalog(from data: Data, baseURL: String = "https://app.xuewan.uk") -> (categories: [String], apps: [CarMarketApp]) {
        guard let json = try? JSONSerialization.jsonObject(with: data) else {
            return ([], [])
        }
        var rawCategories: [String] = []
        let rawApps: [[String: Any]]
        if let arr = json as? [[String: Any]] {
            rawApps = arr
        } else if let obj = json as? [String: Any], let arr = obj["apps"] as? [[String: Any]] {
            rawApps = arr
            rawCategories = (obj["categories"] as? [String]) ?? []
        } else {
            return ([], [])
        }

        var apps: [CarMarketApp] = []
        var derivedCategories: [String] = []
        for entry in rawApps {
            guard let id = (entry["id"] as? NSNumber)?.intValue, id > 0 else { continue }
            let name = ((entry["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            let category = ((entry["category"] as? String) ?? "其他").trimmingCharacters(in: .whitespacesAndNewlines)
            if !category.isEmpty && !derivedCategories.contains(category) {
                derivedCategories.append(category)
            }
            let version = ((entry["version"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let desc = ((entry["description"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let count = (entry["download_count"] as? NSNumber)?.intValue ?? 0

            var features: [String] = []
            if let rawFeatures = entry["features"] as? [[Any]] {
                for pair in rawFeatures.prefix(12) {
                    let parts = pair.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    if !parts.isEmpty {
                        features.append(parts.joined(separator: "："))
                    }
                }
            }

            var iconURL: URL?
            if let rawIcon = (entry["icon_url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !rawIcon.isEmpty {
                if rawIcon.hasPrefix("http://") || rawIcon.hasPrefix("https://") {
                    iconURL = URL(string: rawIcon)
                } else if rawIcon.hasPrefix("/") {
                    iconURL = URL(string: baseURL + rawIcon)
                }
            }

            let rawPkgs = (entry["packages"] as? [[String: Any]]) ?? []
            let packages = rawPkgs.compactMap { CarMarketPackage.parse(from: $0) }
            apps.append(CarMarketApp(
                id: id,
                name: name,
                category: category.isEmpty ? "其他" : category,
                version: version,
                description: desc,
                features: features,
                iconURL: iconURL,
                downloadCount: count,
                packages: packages
            ))
        }

        let finalCategories = rawCategories.isEmpty ? derivedCategories : rawCategories
        return (finalCategories, apps)
    }

    public static func parseDownloadURL(from data: Data) -> (url: URL, isDirectAPK: Bool)? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = (obj["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty
        else {
            return nil
        }
        // Prefer HTTPS when server returns http:// on known web links if possible, otherwise keep original
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return nil
        }
        let lowerPath = url.path.lowercased()
        let isDirect = lowerPath.hasSuffix(".apk") || lowerPath.hasSuffix(".bin")
        return (url, isDirect)
    }
}

import CoreFoundation
import Foundation

// MARK: - Official Community Announcements

public struct CommunityAnnouncement: Identifiable, Equatable, Hashable, Codable, Sendable {
    public let id: Int64
    public let text: String
    public let createdAt: Int64
    public let isOfficial: Bool
    public let authorName: String?
    public let category: String?

    public init(
        id: Int64,
        text: String,
        createdAt: Int64,
        isOfficial: Bool = true,
        authorName: String? = nil,
        category: String? = nil
    ) {
        self.id = id
        self.text = text
        self.createdAt = createdAt
        self.isOfficial = isOfficial
        self.authorName = authorName
        self.category = category
    }

    public var createdDate: Date? {
        guard createdAt > 0 else { return nil }
        let seconds = createdAt > 10_000_000_000 ? Double(createdAt) / 1000.0 : Double(createdAt)
        return Date(timeIntervalSince1970: seconds)
    }

    public static func parseList(from dataObject: [String: Any]) -> [CommunityAnnouncement] {
        parseMessages(from: dataObject, officialOnly: true)
    }

    public static func parseAllMessages(from dataObject: [String: Any]) -> [CommunityAnnouncement] {
        parseMessages(from: dataObject, officialOnly: false)
    }

    private static func parseMessages(from dataObject: [String: Any], officialOnly: Bool) -> [CommunityAnnouncement] {
        guard let messages = dataObject["messages"] as? [[String: Any]] else {
            return []
        }
        var seen: Set<Int64> = []
        var items: [CommunityAnnouncement] = []
        for entry in messages {
            let official = (entry["official"] as? Bool) ?? false
            if officialOnly && !official { continue }
            guard let id = (entry["id"] as? NSNumber)?.int64Value, id > 0 else { continue }
            guard seen.insert(id).inserted else { continue }
            let text = (entry["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { continue }
            let createdAt = (entry["created_at"] as? NSNumber)?.int64Value ?? 0
            let rawAuthor = (entry["author"] as? String)
                ?? (entry["nickname"] as? String)
                ?? (entry["sender"] as? String)
            let author = rawAuthor?.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawCat = (entry["kind"] as? String) ?? (entry["type"] as? String)
            let cat = rawCat?.trimmingCharacters(in: .whitespacesAndNewlines)
            items.append(CommunityAnnouncement(
                id: id,
                text: text,
                createdAt: createdAt,
                isOfficial: official,
                authorName: (author?.isEmpty == false) ? author : nil,
                category: (cat?.isEmpty == false) ? cat : nil
            ))
        }
        return items.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
            return lhs.id > rhs.id
        }
    }
}

// MARK: - Pedestrian Dwell Alert (`/vehicles/<id>/pedestrian-alert`)

public struct PedestrianAlertField: Identifiable, Equatable, Sendable {
    public var id: String { key }
    public let key: String
    public let label: String
    public var value: Int

    public init(key: String, label: String, value: Int) {
        self.key = key
        self.label = label
        self.value = value
    }

    public var stepSize: Int {
        let lower = key.lowercased()
        if lower.contains("cooldown") || lower.contains("silent") || lower.contains("mute") || lower.contains("window") || lower.contains("remind") {
            return 10
        }
        if lower.contains("dwell") || lower.contains("interval") || lower.contains("sec") {
            return 5
        }
        return 1
    }

    public static func friendlyLabel(for key: String) -> String {
        switch key.lowercased() {
        case "dwell_seconds", "dwell_sec", "min_dwell_sec": return "停留触发时长（秒）"
        case "window_seconds", "window_sec": return "检测时间窗口（秒）"
        case "cooldown_seconds", "cooldown_sec": return "提醒冷却间隔（秒）"
        case "min_hits", "hit_count": return "连续命中次数"
        case "silent_seconds", "mute_sec": return "静默保护时长（秒）"
        case "interval_seconds", "poll_sec": return "采样间隔（秒）"
        case "remind_interval_sec", "remind_interval_seconds": return "重复提醒间隔（秒）"
        case "distance_m", "max_distance_m": return "监测距离上限（米）"
        case "radius_m": return "监测半径（米）"
        case "hourly_limit": return "每小时最大提醒次数"
        case "daily_limit": return "每日最大提醒次数"
        case "incident_limit": return "单次事件最大提醒数"
        default: return key
        }
    }
}

public struct PedestrianAlertState: Equatable, Sendable {
    public let allowed: Bool
    public let revision: Int
    public var enabled: Bool
    public var policeOnly: Bool
    public var lockedOnly: Bool
    public var numericFields: [PedestrianAlertField]
    public let incidentId: String?
    public let statusSummary: String?

    public init(
        allowed: Bool,
        revision: Int,
        enabled: Bool,
        policeOnly: Bool,
        lockedOnly: Bool,
        numericFields: [PedestrianAlertField],
        incidentId: String?,
        statusSummary: String?
    ) {
        self.allowed = allowed
        self.revision = revision
        self.enabled = enabled
        self.policeOnly = policeOnly
        self.lockedOnly = lockedOnly
        self.numericFields = numericFields
        self.incidentId = incidentId
        self.statusSummary = statusSummary
    }

    public static func parse(from dataObject: [String: Any]) -> PedestrianAlertState {
        let allowed = (dataObject["allowed"] as? Bool) ?? false
        let config = (dataObject["config"] as? [String: Any]) ?? [:]
        let revision = (config["revision"] as? NSNumber)?.intValue ?? 0
        let enabled = (config["enabled"] as? Bool) ?? false
        let policeOnly = (config["police_only"] as? Bool) ?? true
        let lockedOnly = (config["locked_only"] as? Bool) ?? true
        let incidentRaw = (dataObject["incident_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let incidentId = (incidentRaw?.isEmpty == false) ? incidentRaw : nil
        let summary = (dataObject["message"] as? String) ?? (dataObject["reason"] as? String)

        let reservedKeys: Set<String> = ["revision", "enabled", "police_only", "locked_only"]
        var fields: [PedestrianAlertField] = []
        for key in config.keys.sorted() where !reservedKeys.contains(key) {
            if let num = config[key] as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() {
                fields.append(PedestrianAlertField(
                    key: key,
                    label: PedestrianAlertField.friendlyLabel(for: key),
                    value: num.intValue
                ))
            }
        }

        return PedestrianAlertState(
            allowed: allowed,
            revision: revision,
            enabled: enabled,
            policeOnly: policeOnly,
            lockedOnly: lockedOnly,
            numericFields: fields,
            incidentId: incidentId,
            statusSummary: summary
        )
    }

    public func buildSavePayload() -> [String: Any] {
        var payload: [String: Any] = [
            "revision": revision,
            "operation": "save",
            "enabled": enabled,
            "police_only": policeOnly,
            "locked_only": lockedOnly,
            "pause_minutes": 0
        ]
        for field in numericFields {
            payload[field.key] = field.value
        }
        return payload
    }

    public func buildPausePayload(minutes: Int) -> [String: Any] {
        [
            "revision": revision,
            "operation": minutes > 0 ? "pause" : "resume",
            "pause_minutes": max(0, minutes)
        ]
    }

    public func buildAckPayload() -> [String: Any]? {
        guard let incidentId, !incidentId.isEmpty else { return nil }
        return [
            "revision": revision,
            "operation": "ack",
            "incident": incidentId,
            "pause_minutes": 0
        ]
    }
}

// MARK: - Feedback Submission Modules

public enum FeedbackModule: String, CaseIterable, Identifiable, Sendable {
    case remoteView = "remote_view"
    case lightLibrary = "lights"
    case dashcam = "dashcam"
    case installer = "installer"
    case lightStudio = "studio"
    case other = "other"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .remoteView: return "远程查看 / 喊话"
        case .lightLibrary: return "灯语库与车控"
        case .dashcam: return "行车记录仪"
        case .installer: return "车机安装与升级"
        case .lightStudio: return "灯语创作"
        case .other: return "其他建议与问题"
        }
    }
}

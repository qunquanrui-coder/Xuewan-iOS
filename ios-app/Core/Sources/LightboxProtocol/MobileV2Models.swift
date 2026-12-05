import Foundation

// MARK: - Vehicle Pairing QR (`lightbox://pair?v=2&ticket=...`)

public struct VehiclePairingTicket: Equatable, Sendable {
    public let ticket: String
    public let version: Int

    public init(ticket: String, version: Int = 2) {
        self.ticket = ticket
        self.version = version
    }

    public static func parse(qrString: String) -> VehiclePairingTicket? {
        let trimmed = qrString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "lightbox",
              components.host?.lowercased() == "pair",
              components.user == nil,
              components.password == nil,
              components.port == nil,
              components.fragment == nil,
              components.path.isEmpty || components.path == "/"
        else {
            return nil
        }

        let items = components.queryItems ?? []
        guard items.count == 2 else { return nil }
        var map: [String: String] = [:]
        for item in items {
            guard let value = item.value, map[item.name] == nil else { return nil }
            map[item.name] = value
        }
        guard map["v"] == "2",
              let ticket = map["ticket"],
              isValidTicket(ticket)
        else {
            return nil
        }
        return VehiclePairingTicket(ticket: ticket, version: 2)
    }

    public static func isValidTicket(_ ticket: String) -> Bool {
        guard (32...256).contains(ticket.count) else { return false }
        return ticket.unicodeScalars.allSatisfy { s in
            (s.value >= 48 && s.value <= 57) ||
            (s.value >= 65 && s.value <= 90) ||
            (s.value >= 97 && s.value <= 122) ||
            s.value == 95 || s.value == 45
        }
    }
}

// MARK: - Mobile v2 API Identity, Account & Bound Vehicle

public struct MobileInstallIdentity: Equatable, Codable, Sendable {
    public let installId: String
    public let installSecret: String
    public let stableDeviceHash: String

    public init(installId: String, installSecret: String, stableDeviceHash: String) {
        self.installId = installId
        self.installSecret = installSecret
        self.stableDeviceHash = stableDeviceHash
    }
}

public struct MobileAccountSession: Equatable, Codable, Sendable {
    public let accessToken: String
    public let accessExpiresAt: Int64
    public let refreshToken: String
    public let refreshExpiresAt: Int64
    public let deviceId: String

    public init(
        accessToken: String,
        accessExpiresAt: Int64,
        refreshToken: String,
        refreshExpiresAt: Int64,
        deviceId: String
    ) {
        self.accessToken = accessToken
        self.accessExpiresAt = accessExpiresAt
        self.refreshToken = refreshToken
        self.refreshExpiresAt = refreshExpiresAt
        self.deviceId = deviceId
    }

    public func isAccessValid(now: Int64 = Int64(Date().timeIntervalSince1970), leeway: Int64 = 60) -> Bool {
        accessExpiresAt > now + leeway
    }

    public func isRefreshValid(now: Int64 = Int64(Date().timeIntervalSince1970)) -> Bool {
        refreshExpiresAt > now
    }

    public static func parse(from dataObject: [String: Any]) throws -> MobileAccountSession {
        guard let accessToken = dataObject["access_token"] as? String, !accessToken.isEmpty,
              let refreshToken = dataObject["refresh_token"] as? String, !refreshToken.isEmpty,
              let device = dataObject["device"] as? [String: Any],
              let deviceId = device["id"] as? String, !deviceId.isEmpty
        else {
            throw MobileAPIError(httpStatus: 200, code: "INVALID_RESPONSE", serverMessage: "登录凭据字段缺失")
        }
        let accessExpiresAt = (dataObject["access_expires_at"] as? NSNumber)?.int64Value ?? 0
        let refreshExpiresAt = (dataObject["refresh_expires_at"] as? NSNumber)?.int64Value ?? 0
        return MobileAccountSession(
            accessToken: accessToken,
            accessExpiresAt: accessExpiresAt,
            refreshToken: refreshToken,
            refreshExpiresAt: refreshExpiresAt,
            deviceId: deviceId
        )
    }
}

public struct BoundVehicle: Equatable, Hashable, Codable, Identifiable, Sendable {
    public var id: String { bindingId }

    public let bindingId: String
    public let vehicleName: String
    public let lightboxVersion: String
    public let lightboxLatestVersion: String
    public let lightboxLatestVersionCode: Int
    public let lightboxLatestNotes: String
    public let lightboxUpdateAvailable: Bool

    public init(
        bindingId: String,
        vehicleName: String,
        lightboxVersion: String = "",
        lightboxLatestVersion: String = "",
        lightboxLatestVersionCode: Int = 0,
        lightboxLatestNotes: String = "",
        lightboxUpdateAvailable: Bool = false
    ) {
        self.bindingId = bindingId
        self.vehicleName = vehicleName
        self.lightboxVersion = lightboxVersion
        self.lightboxLatestVersion = lightboxLatestVersion
        self.lightboxLatestVersionCode = lightboxLatestVersionCode
        self.lightboxLatestNotes = lightboxLatestNotes
        self.lightboxUpdateAvailable = lightboxUpdateAvailable
    }

    public static func parse(from dict: [String: Any], fallbackName: String = "我的 LIGHTBOX") -> BoundVehicle? {
        guard let bindingId = dict["binding_id"] as? String, !bindingId.isEmpty else {
            return nil
        }
        let rawName = (dict["vehicle_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let vehicleName = (rawName?.isEmpty == false) ? rawName! : fallbackName
        let version = (dict["lightbox_version"] as? String) ?? ""
        let latestVersion = (dict["lightbox_latest_version"] as? String) ?? ""
        let latestCode = (dict["lightbox_latest_version_code"] as? NSNumber)?.intValue ?? 0
        let latestNotes = (dict["lightbox_latest_notes"] as? String) ?? ""
        let updateAvailable = (dict["lightbox_update_available"] as? Bool) ?? false
        return BoundVehicle(
            bindingId: bindingId,
            vehicleName: vehicleName,
            lightboxVersion: version,
            lightboxLatestVersion: latestVersion,
            lightboxLatestVersionCode: latestCode,
            lightboxLatestNotes: latestNotes,
            lightboxUpdateAvailable: updateAvailable
        )
    }
}

public struct MobileAPIError: Error, LocalizedError, Equatable, Sendable {
    public let httpStatus: Int
    public let code: String
    public let serverMessage: String

    public init(httpStatus: Int, code: String, serverMessage: String) {
        self.httpStatus = httpStatus
        self.code = code
        self.serverMessage = serverMessage
    }

    public var errorDescription: String? {
        let trimmed = serverMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        switch httpStatus {
        case 401:
            return "本机安全凭据已失效，请重新扫描车机绑定二维码。"
        case 403:
            if trimmed.contains("远程查看") || trimmed.contains("LIGHTBOX") || !trimmed.isEmpty {
                return trimmed
            }
            return "当前手机无权访问该车辆。"
        case 404:
            return trimmed.isEmpty ? "配对票据或车辆绑定不存在。" : trimmed
        case 409:
            return trimmed.isEmpty ? "二维码已使用，或车辆绑定数量已达上限。" : trimmed
        case 410:
            if trimmed.contains("取消") || trimmed.localizedCaseInsensitiveContains("cancel") {
                return "车机已取消本次配对，请在车机重新生成二维码。"
            }
            return "配对二维码已过期，请在车机刷新后重扫。"
        case 429:
            return trimmed.contains("时长") ? trimmed : "操作过于频繁，请稍后重试。"
        case 503:
            return "车辆安全服务暂时不可用，请稍后重试。"
        default:
            return trimmed.isEmpty ? "服务返回错误（HTTP \(httpStatus), \(code)）。" : trimmed
        }
    }
}

public enum MobileAPIEnvelope {
    public static func unwrapData(from body: Data, httpStatus: Int) throws -> Any {
        guard let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            throw MobileAPIError(
                httpStatus: httpStatus,
                code: "INVALID_RESPONSE",
                serverMessage: httpStatus == 503 ? "服务未配置" : "服务返回了无效数据"
            )
        }
        let codeNum = (root["code"] as? NSNumber)?.intValue ?? -1
        if (200..<300).contains(httpStatus), codeNum == 0 {
            return root["data"] ?? NSNull()
        }
        let codeStr: String
        if let s = root["code"] as? String, !s.isEmpty {
            codeStr = s
        } else if let n = root["code"] as? NSNumber {
            codeStr = n.stringValue
        } else {
            codeStr = String(httpStatus)
        }
        let msg = (root["msg"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = (root["detail"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = (msg?.isEmpty == false ? msg : detail) ?? ""
        throw MobileAPIError(httpStatus: httpStatus, code: codeStr, serverMessage: message)
    }

    /// `/vehicles` may return a bare array or wrap it as `{vehicles|items|list: [...]}`.
    public static func extractObjectList(_ raw: Any, keys: [String] = ["vehicles", "items", "list", "bindings"]) -> [[String: Any]]? {
        if let list = raw as? [[String: Any]] { return list }
        if let dict = raw as? [String: Any] {
            for key in keys {
                if let list = dict[key] as? [[String: Any]] { return list }
            }
            if dict["binding_id"] != nil { return [dict] }
        }
        return nil
    }

    /// Feedback/receipt ids are numeric in v2 but tolerate string ids from future servers.
    public static func extractIdentifier(_ raw: Any?) -> String? {
        if let n = raw as? NSNumber { return n.stringValue }
        if let s = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { return s }
        return nil
    }
}

// MARK: - RTC / Control Session Ticket

public struct RTCSessionTicket: Equatable, Sendable {
    public let wsURL: URL
    public let wsFallbackURL: URL
    public let wsToken: String
    public let expiresAt: Int64
    public let telemetryURL: URL
    public let telemetryFallbackURL: URL
    public let purpose: String
    public let remotePlan: String
    public let quality: Int
    public let dailyLimitSec: Int
    public let dailyUsedSec: Int
    public let dailyRemainingSec: Int
    public let sessionLimitSec: Int

    public static func parse(
        from dataObject: [String: Any],
        bindingId: String,
        requestedPurpose: String,
        requestedQuality: Int
    ) throws -> RTCSessionTicket {
        let wsPath = (dataObject["ws_path"] as? String) ?? "/rtc-v2"
        guard wsPath == "/rtc-v2" else {
            throw MobileAPIError(httpStatus: 200, code: "INVALID_WS_PATH", serverMessage: "服务端返回了非预期的安全会话地址：\(wsPath)")
        }
        guard let wsToken = dataObject["ws_token"] as? String, !wsToken.isEmpty else {
            throw MobileAPIError(httpStatus: 200, code: "MISSING_WS_TOKEN", serverMessage: "服务端未返回安全会话令牌")
        }
        let expiresAt = (dataObject["expires_at"] as? NSNumber)?.int64Value ?? 0
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encodedBinding = bindingId.addingPercentEncoding(withAllowedCharacters: allowed) ?? bindingId

        guard let wsURL = URL(string: "wss://api.xuewan.uk\(wsPath)"),
              let wsFallbackURL = URL(string: "wss://119.91.117.52:8444\(wsPath)"),
              let telemetryURL = URL(string: "https://api.xuewan.uk/api/mobile/v2/vehicles/\(encodedBinding)/rtc-telemetry"),
              let telemetryFallbackURL = URL(string: "https://119.91.117.52:8444/api/mobile/v2/vehicles/\(encodedBinding)/rtc-telemetry")
        else {
            throw MobileAPIError(httpStatus: 200, code: "INVALID_URL", serverMessage: "无法构造安全信令地址")
        }

        let purpose = (dataObject["purpose"] as? String) ?? requestedPurpose
        let remotePlan = (dataObject["remote_plan"] as? String) ?? (requestedPurpose == "view" ? "smooth" : "control")
        let quality = (dataObject["quality"] as? NSNumber)?.intValue ?? requestedQuality
        return RTCSessionTicket(
            wsURL: wsURL,
            wsFallbackURL: wsFallbackURL,
            wsToken: wsToken,
            expiresAt: expiresAt,
            telemetryURL: telemetryURL,
            telemetryFallbackURL: telemetryFallbackURL,
            purpose: purpose,
            remotePlan: remotePlan,
            quality: quality,
            dailyLimitSec: (dataObject["daily_limit_sec"] as? NSNumber)?.intValue ?? 0,
            dailyUsedSec: (dataObject["daily_used_sec"] as? NSNumber)?.intValue ?? 0,
            dailyRemainingSec: (dataObject["daily_remaining_sec"] as? NSNumber)?.intValue ?? 0,
            sessionLimitSec: (dataObject["session_limit_sec"] as? NSNumber)?.intValue ?? 0
        )
    }
}

// MARK: - Vehicle Control & Light Show Library (`/rtc-v2` mode=control)

public struct ControlCapabilities: Equatable, Sendable {
    public static let whitelist: [String: Set<String>] = [
        "lights": ["status", "resume", "pause", "stop_all", "apply_builtin"],
        "lights.scene": ["clear", "set_gaze"],
        "lights.library": ["catalog", "play", "stop"],
        "wallpaper": ["status"],
        "dashcam": ["status", "start", "stop"],
        "find_car": ["announce"],
        "vehicle_info": ["status"]
    ]

    public let supported: [String: Set<String>]

    public init(supported: [String: Set<String>] = [:]) {
        self.supported = supported
    }

    public static func isWhitelisted(capability: String, action: String) -> Bool {
        whitelist[capability]?.contains(action) ?? false
    }

    public func supports(capability: String, action: String) -> Bool {
        supported[capability]?.contains(action) ?? false
    }

    public static func parse(from raw: Any?) -> ControlCapabilities {
        var result: [String: Set<String>] = [:]
        func add(_ cap: String, _ act: String) {
            guard isWhitelisted(capability: cap, action: act) else { return }
            result[cap, default: []].insert(act)
        }
        func addDotOrColon(_ entry: String) {
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let idx = trimmed.lastIndex(where: { $0 == ":" || $0 == "." }) else { return }
            let cap = String(trimmed[..<idx])
            let act = String(trimmed[trimmed.index(after: idx)...])
            add(cap, act)
        }

        if let dict = raw as? [String: Any] {
            for (key, value) in dict where key != "t" {
                if let arr = value as? [String] {
                    for action in arr { add(key, action) }
                } else if let nested = value as? [String: Any] {
                    for (action, enabled) in nested where (enabled as? Bool) == true {
                        add(key, action)
                    }
                } else if let str = value as? String {
                    add(key, str)
                }
            }
        } else if let arr = raw as? [Any] {
            for item in arr {
                if let str = item as? String {
                    addDotOrColon(str)
                } else if let dict = item as? [String: Any] {
                    let cap = (dict["capability"] as? String) ?? (dict["id"] as? String) ?? ""
                    if let actions = dict["actions"] as? [String] {
                        for action in actions { add(cap, action) }
                    }
                }
            }
        } else if let str = raw as? String {
            addDotOrColon(str)
        }

        return ControlCapabilities(supported: result)
    }
}

public struct LightLibraryItem: Identifiable, Equatable, Hashable, Codable, Sendable {
    public let id: String
    public let key: String
    public let label: String
    public let type: String
    public let source: String
    public let isFactory: Bool

    public init(id: String, key: String, label: String, type: String, source: String, isFactory: Bool) {
        self.id = id
        self.key = key
        self.label = label
        self.type = type
        self.source = source
        self.isFactory = isFactory
    }

    public var sourceLabel: String {
        if isFactory { return "原厂" }
        switch source {
        case "builtin": return "系统自带"
        case "market": return "灯语市场"
        case "ai": return "AI 创作"
        case "import": return "本地导入"
        default: return source
        }
    }

    public var typeLabel: String {
        switch type {
        case "static": return "静态"
        case "dynamic": return "动态"
        case "realtime": return "实时"
        case "blast": return "爆闪"
        default: return type
        }
    }

    public static func parseLibrary(from raw: Any?) -> (revision: String, items: [LightLibraryItem]) {
        guard let dict = raw as? [String: Any],
              let rawItems = dict["items"] as? [[String: Any]]
        else {
            return ("", [])
        }
        let validTypes: Set<String> = ["static", "dynamic", "realtime", "blast"]
        let validSources: Set<String> = ["builtin", "market", "ai", "import"]

        var seen: Set<String> = []
        var items: [LightLibraryItem] = []
        for entry in rawItems.prefix(500) {
            let id = (entry["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let key = (entry["key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let rawLabel = (entry["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let label = String(rawLabel.prefix(64))
            let type = (entry["type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let source = (entry["source"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let factory = (entry["factory"] as? Bool) ?? false

            guard (3...160).contains(id.count),
                  (1...96).contains(key.count),
                  !label.isEmpty,
                  validTypes.contains(type),
                  validSources.contains(source),
                  seen.insert(id).inserted
            else {
                continue
            }
            items.append(LightLibraryItem(id: id, key: key, label: label, type: type, source: source, isFactory: factory))
        }
        let revision = String(((dict["revision"] as? String) ?? "").prefix(32))
        return (revision, items)
    }
}

/// Built-in car light effects announced in `authok.catalog`, applied via `lights.apply_builtin {key}`.
public struct BuiltinLightPreset: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { key }
    public let key: String
    public let label: String

    public init(key: String, label: String) {
        self.key = key
        self.label = label
    }

    private static func isValidKey(_ key: String) -> Bool {
        guard (1...96).contains(key.count) else { return false }
        return key.unicodeScalars.allSatisfy { s in
            CharacterSet.alphanumerics.contains(s) || s == "_" || s == "-" || s == "." || s == ":"
        }
    }

    /// Lenient parser accepting `[{key,label}]`, `{items|builtins|effects: [...]}`, `{key: label}` or `["key"]`.
    public static func parseCatalog(from raw: Any?) -> [BuiltinLightPreset] {
        var result: [BuiltinLightPreset] = []
        var seen: Set<String> = []

        func append(key rawKey: String?, label rawLabel: String?) {
            let key = (rawKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard isValidKey(key), seen.insert(key).inserted else { return }
            let label = String(((rawLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)).prefix(48))
            result.append(BuiltinLightPreset(key: key, label: label.isEmpty ? key : label))
        }

        func parseArray(_ arr: [Any]) {
            for entry in arr.prefix(200) {
                if let str = entry as? String {
                    append(key: str, label: nil)
                } else if let dict = entry as? [String: Any] {
                    if let enabled = dict["enabled"] as? Bool, !enabled { continue }
                    let key = (dict["key"] as? String) ?? (dict["id"] as? String) ?? (dict["name"] as? String)
                    let label = (dict["label"] as? String) ?? (dict["title"] as? String) ?? (dict["name"] as? String)
                    append(key: key, label: label)
                }
            }
        }

        if let arr = raw as? [Any] {
            parseArray(arr)
        } else if let dict = raw as? [String: Any] {
            if let arr = (dict["items"] ?? dict["builtins"] ?? dict["builtin"] ?? dict["effects"]) as? [Any] {
                parseArray(arr)
            } else {
                for (key, value) in dict.sorted(by: { $0.key < $1.key }) where key != "revision" && key != "t" {
                    if let label = value as? String {
                        append(key: key, label: label)
                    } else if let nested = value as? [String: Any] {
                        append(key: key, label: (nested["label"] as? String) ?? (nested["title"] as? String))
                    }
                }
            }
        }
        return result
    }
}

public enum ControlProtocolCodec {
    /// Finds the light configuration revision required by `apply_builtin` / `lights.scene.*`
    /// regardless of whether the car reported it at top level or nested under `lights.` / `state.`.
    public static func configRevision(in state: [String: String]) -> String? {
        let preferred = ["configRevision", "lights.configRevision", "config_revision", "lights.config_revision"]
        for key in preferred {
            if let value = state[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                return value
            }
        }
        let fallback = state
            .filter { key, value in
                let leaf = key.split(separator: ".").last.map(String.init)?.lowercased() ?? ""
                return (leaf == "configrevision" || leaf == "config_revision")
                    && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            .sorted { $0.key.count < $1.key.count }
            .first
        return fallback?.value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func flattenState(_ raw: Any?, maxDepth: Int = 6) -> [String: String] {
        guard let dict = raw as? [String: Any] else { return [:] }
        var output: [String: String] = [:]
        func walk(_ obj: [String: Any], prefix: String, depth: Int) {
            guard depth <= maxDepth else { return }
            for (key, value) in obj {
                if prefix.isEmpty && (key == "t" || key == "lightLibrary") { continue }
                let fullKey = prefix.isEmpty ? key : "\(prefix).\(key)"
                if let nested = value as? [String: Any] {
                    walk(nested, prefix: fullKey, depth: depth + 1)
                } else if let arr = value as? [Any] {
                    output[fullKey] = arr.map { "\($0)" }.joined(separator: ",")
                } else if !(value is NSNull) {
                    output[fullKey] = "\(value)"
                }
            }
        }
        walk(dict, prefix: "", depth: 0)
        return output
    }

    public static func encodeJSON(_ object: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: []),
              let text = String(data: data, encoding: .utf8)
        else {
            return nil
        }
        return text
    }

    public static func readyMessage(session: String) -> String? {
        encodeJSON(["t": "ready", "session": session])
    }

    public static func controlAuthMessage(session: String) -> String? {
        encodeJSON([
            "t": "auth",
            "session": session,
            "mode": "control",
            "client": [
                "platform": "ios",
                "protocol": 2
            ]
        ])
    }

    public static func controlCommandMessage(
        id: String,
        session: String,
        capability: String,
        action: String,
        args: [String: Any] = [:]
    ) -> String? {
        encodeJSON([
            "t": "control",
            "id": id,
            "session": session,
            "capability": capability,
            "action": action,
            "args": args
        ])
    }

    public static func byeMessage(session: String, reason: String) -> String? {
        encodeJSON(["t": "bye", "session": session, "reason": reason])
    }

    /// Unwraps optional `{"t":"relay","message":{...}}` envelope used by `/rtc-v2`.
    public static func unwrapRelayJSON(_ text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8),
              var json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else {
            return nil
        }
        if (json["t"] as? String) == "relay" {
            guard let inner = json["message"] as? [String: Any] else { return nil }
            json = inner
        }
        return json
    }
}

// MARK: - Remote View Signaling Models (`/rtc-v2` mode=view)

public enum RemoteCameraRole: String, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case front
    case rear
    case left
    case right
    case cabin1
    case cabin2
    case other

    public var id: String { rawValue }

    public var defaultTitle: String {
        switch self {
        case .front: return "前视"
        case .rear: return "后视"
        case .left: return "左侧"
        case .right: return "右侧"
        case .cabin1: return "车内1"
        case .cabin2: return "车内2"
        case .other: return "其他"
        }
    }

    public var sortOrder: Int {
        switch self {
        case .front: return 0
        case .rear: return 1
        case .left: return 2
        case .right: return 3
        case .cabin1: return 4
        case .cabin2: return 5
        case .other: return 6
        }
    }

    /// Standard Lynk & Co 900 camera IDs used as fallback when car `camlist` has not arrived yet.
    public var fallbackCameraId: String? {
        switch self {
        case .front: return "4"
        case .rear: return "5"
        case .left: return "6"
        case .right: return "7"
        case .cabin1: return "15"
        case .cabin2: return "oms_inner_front"
        case .other: return nil
        }
    }
}

public struct RemoteCameraInfo: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let isAvailable: Bool

    public init(id: String, name: String, isAvailable: Bool) {
        self.id = id
        self.name = name
        self.isAvailable = isAvailable
    }

    public var role: RemoteCameraRole {
        let lowId = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let lowName = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lowId {
        case "4", "10": return .front
        case "5", "11": return .rear
        case "6", "12": return .left
        case "7", "13": return .right
        case "15", "30": return .cabin1
        case "oms_inner_front": return .cabin2
        default: break
        }
        if lowName.contains("车内2") || lowName.contains("内2") || lowId.contains("oms") {
            return .cabin2
        }
        if lowName.contains("车内") || lowName.contains("座舱") || lowName.contains("cabin") || lowName.contains("inner") {
            return .cabin1
        }
        if lowName.contains("前") || lowName.contains("front") || lowId.contains("front") {
            return .front
        }
        if lowName.contains("后") || lowName.contains("rear") || lowName.contains("back") || lowId.contains("rear") || lowId.contains("back") {
            return .rear
        }
        if lowName.contains("左") || lowName.contains("left") || lowId.contains("left") {
            return .left
        }
        if lowName.contains("右") || lowName.contains("right") || lowId.contains("right") {
            return .right
        }
        return .other
    }

    public static func friendlyName(for id: String, rawName: String?, fallbackIndex: Int) -> String {
        if let rawName = rawName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawName.isEmpty,
           !rawName.hasPrefix("摄像头") {
            return rawName
        }
        switch id {
        case "4", "10": return "前视"
        case "5", "11": return "后视"
        case "6", "12": return "左侧"
        case "7", "13": return "右侧"
        case "15", "30": return "车内1"
        case "oms_inner_front": return "车内2"
        default: return "摄像头 \(fallbackIndex + 1)"
        }
    }

    /// Android 2.5.0 un-mirrors the second cabin camera; its raw frames arrive horizontally flipped.
    public static func requiresHorizontalUnmirror(cameraId: String?) -> Bool {
        cameraId == "oms_inner_front"
    }

    public static func extractIdString(_ raw: Any?) -> String? {
        if let s = raw as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let n = raw as? NSNumber {
            return n.stringValue
        }
        return nil
    }

    public static func parseCurrentCameraId(from json: [String: Any]) -> String? {
        for key in ["current", "active", "active_id", "activeId", "cam", "cam_id", "camId", "camera_id", "id"] {
            if let value = extractIdString(json[key]) {
                return value
            }
        }
        return nil
    }

    /// Resilient parser accepting `cams` / `cameras` / `list` / `items`, string or numeric IDs, and bool or 0/1 availability.
    public static func parseCamList(from json: [String: Any]) -> [RemoteCameraInfo] {
        let rawArray = (json["cams"] ?? json["cameras"] ?? json["list"] ?? json["items"]) as? [Any]
        guard let rawArray else { return [] }

        var seen: Set<String> = []
        var items: [RemoteCameraInfo] = []
        for (index, element) in rawArray.enumerated() {
            if let entry = element as? [String: Any] {
                let id = extractIdString(entry["id"])
                    ?? extractIdString(entry["cam_id"])
                    ?? extractIdString(entry["camId"])
                    ?? extractIdString(entry["camera_id"])
                guard let id, seen.insert(id).inserted else { continue }
                let rawName = (entry["name"] as? String)
                    ?? (entry["label"] as? String)
                    ?? (entry["title"] as? String)
                let name = friendlyName(for: id, rawName: rawName, fallbackIndex: index)
                let avail: Bool
                if let b = entry["avail"] as? Bool {
                    avail = b
                } else if let b = entry["available"] as? Bool {
                    avail = b
                } else if let b = entry["enabled"] as? Bool {
                    avail = b
                } else if let n = (entry["avail"] ?? entry["available"] ?? entry["enabled"]) as? NSNumber {
                    avail = n.intValue != 0
                } else {
                    avail = true
                }
                items.append(RemoteCameraInfo(id: id, name: name, isAvailable: avail))
            } else if let id = extractIdString(element), seen.insert(id).inserted {
                let name = friendlyName(for: id, rawName: nil, fallbackIndex: index)
                items.append(RemoteCameraInfo(id: id, name: name, isAvailable: true))
            }
        }

        return items.sorted { lhs, rhs in
            if lhs.role.sortOrder != rhs.role.sortOrder {
                return lhs.role.sortOrder < rhs.role.sortOrder
            }
            return lhs.id < rhs.id
        }
    }

    /// Standard fallback list for Lynk & Co 900 when car has not yet pushed `camlist`.
    public static let lynk900FallbackCameras: [RemoteCameraInfo] = [
        RemoteCameraInfo(id: "4", name: "前视", isAvailable: true),
        RemoteCameraInfo(id: "5", name: "后视", isAvailable: true),
        RemoteCameraInfo(id: "6", name: "左侧", isAvailable: true),
        RemoteCameraInfo(id: "7", name: "右侧", isAvailable: true),
        RemoteCameraInfo(id: "15", name: "车内1", isAvailable: true),
        RemoteCameraInfo(id: "oms_inner_front", name: "车内2", isAvailable: true)
    ]
}

public struct RemoteICEServer: Equatable, Sendable {
    public let urls: [String]
    public let username: String?
    public let credential: String?

    public init(urls: [String], username: String? = nil, credential: String? = nil) {
        self.urls = urls
        self.username = username
        self.credential = credential
    }

    public static func parseList(from raw: Any?) -> [RemoteICEServer] {
        guard let arr = raw as? [[String: Any]] else { return [] }
        var servers: [RemoteICEServer] = []
        for entry in arr {
            var urls: [String] = []
            if let urlArray = entry["urls"] as? [String] {
                urls = urlArray.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            } else if let single = entry["urls"] as? String {
                let trimmed = single.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { urls = [trimmed] }
            }
            guard !urls.isEmpty else { continue }
            let username = (entry["username"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let credential = (entry["credential"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            servers.append(RemoteICEServer(
                urls: urls,
                username: username?.isEmpty == true ? nil : username,
                credential: credential?.isEmpty == true ? nil : credential
            ))
        }
        return servers
    }
}

public enum RemoteViewCodec {
    public static func viewAuthMessage(session: String, quality: Int) -> String? {
        ControlProtocolCodec.encodeJSON([
            "t": "auth",
            "session": session,
            "mode": "view",
            "quality": quality
        ])
    }

    public static func answerMessage(session: String, sdp: String) -> String? {
        ControlProtocolCodec.encodeJSON([
            "t": "answer",
            "session": session,
            "sdp": sdp
        ])
    }

    public static func reofferMessage(session: String, sdp: String) -> String? {
        ControlProtocolCodec.encodeJSON([
            "t": "reoffer",
            "session": session,
            "sdp": sdp
        ])
    }

    public static func iceCandidateMessage(session: String, candidate: String, sdpMid: String?, sdpMLineIndex: Int32) -> String? {
        ControlProtocolCodec.encodeJSON([
            "t": "ice",
            "session": session,
            "candidate": candidate,
            "sdpMid": sdpMid ?? "",
            "sdpMLineIndex": Int(sdpMLineIndex)
        ])
    }

    public static func switchCameraMessage(session: String, cameraId: String) -> String? {
        ControlProtocolCodec.encodeJSON([
            "t": "cam",
            "session": session,
            "id": cameraId
        ])
    }

    public static func getCamerasMessage(session: String) -> String? {
        ControlProtocolCodec.encodeJSON([
            "t": "getcams",
            "session": session
        ])
    }
}

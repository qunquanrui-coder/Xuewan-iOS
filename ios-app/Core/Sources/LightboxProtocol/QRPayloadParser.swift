import Foundation

enum QRPayload: Equatable, Sendable {
    case adbPairing(serviceName: String, password: String)
    case wifiHotspot(ssid: String, password: String, security: String)
    case url(URL)
    case json(pairs: [(key: String, value: String)], raw: String)
    case text(String)

    static func == (lhs: QRPayload, rhs: QRPayload) -> Bool {
        switch (lhs, rhs) {
        case (.adbPairing(let ls, let lp), .adbPairing(let rs, let rp)):
            return ls == rs && lp == rp
        case (.wifiHotspot(let ls, let lp, let lt), .wifiHotspot(let rs, let rp, let rt)):
            return ls == rs && lp == rp && lt == rt
        case (.url(let l), .url(let r)):
            return l == r
        case (.json(let lp, let lr), .json(let rp, let rr)):
            return lr == rr && lp.count == rp.count && zip(lp, rp).allSatisfy { $0.key == $1.key && $0.value == $1.value }
        case (.text(let l), .text(let r)):
            return l == r
        default:
            return false
        }
    }

    var rawText: String {
        switch self {
        case .adbPairing(let serviceName, let password):
            return "WIFI:T:ADB;S:\(serviceName);P:\(password);;"
        case .wifiHotspot(let ssid, let password, let security):
            return "WIFI:T:\(security);S:\(ssid);P:\(password);;"
        case .url(let url):
            return url.absoluteString
        case .json(_, let raw):
            return raw
        case .text(let value):
            return value
        }
    }

    var kindTitle: String {
        switch self {
        case .adbPairing: return "ADB 无线配对二维码"
        case .wifiHotspot: return "Wi-Fi 热点二维码"
        case .url: return "网页链接"
        case .json: return "JSON 结构化数据"
        case .text: return "文本内容"
        }
    }

    /// Safe diagnostic summary that never exposes Wi-Fi passwords, ADB pairing codes, URL tokens, or raw secrets.
    var redactedLogSummary: String {
        switch self {
        case .adbPairing(let serviceName, _):
            return "\(kindTitle)（服务：\(serviceName)，配对码已脱敏）"
        case .wifiHotspot(let ssid, _, let security):
            return "\(kindTitle)（SSID：\(ssid)，加密：\(security)，密码已脱敏）"
        case .url(let url):
            let host = url.host ?? "未知主机"
            return "\(kindTitle)（主机：\(host)，路径与参数已脱敏）"
        case .json(let pairs, _):
            return "\(kindTitle)（\(pairs.count) 个字段，原文已脱敏）"
        case .text(let value):
            return "\(kindTitle)（\(value.count) 字符，原文已脱敏）"
        }
    }

    static func parse(_ raw: String) -> QRPayload {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("WIFI:") {
            let fields = parseWifiFields(String(trimmed.dropFirst(5)))
            let type = fields["T"] ?? ""
            let ssid = fields["S"] ?? ""
            let pass = fields["P"] ?? ""
            if type.uppercased() == "ADB", !ssid.isEmpty {
                return .adbPairing(serviceName: ssid, password: pass)
            }
            if !ssid.isEmpty {
                return .wifiHotspot(ssid: ssid, password: pass, security: type.isEmpty ? "WPA" : type)
            }
        }
        if let data = trimmed.data(using: .utf8),
           trimmed.hasPrefix("{"),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let pairs = object.keys.sorted().map { key -> (key: String, value: String) in
                let value = object[key].map { String(describing: $0) } ?? ""
                return (key: key, value: value)
            }
            return .json(pairs: pairs, raw: trimmed)
        }
        if let url = URL(string: trimmed),
           let scheme = url.scheme?.lowercased(),
           ["http", "https"].contains(scheme),
           url.host != nil {
            return .url(url)
        }
        return .text(trimmed)
    }

    private static func parseWifiFields(_ body: String) -> [String: String] {
        var result: [String: String] = [:]
        var token = ""
        var escaped = false
        var tokens: [String] = []
        for ch in body {
            if escaped {
                token.append(ch)
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == ";" {
                if !token.isEmpty {
                    tokens.append(token)
                    token = ""
                }
            } else {
                token.append(ch)
            }
        }
        if !token.isEmpty { tokens.append(token) }
        for item in tokens {
            let parts = item.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            result[String(parts[0]).uppercased()] = String(parts[1])
        }
        return result
    }
}

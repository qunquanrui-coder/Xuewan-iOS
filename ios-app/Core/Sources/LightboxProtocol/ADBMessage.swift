import Foundation

enum ADBCommand: UInt32, Equatable, Sendable {
    case sync = 0x434e5953 // "SYNC"
    case cnxn = 0x4e584e43 // "CNXN"
    case auth = 0x48545541 // "AUTH"
    case open = 0x4e45504f // "OPEN"
    case okay = 0x59414b4f // "OKAY"
    case clse = 0x45534c43 // "CLSE"
    case wrte = 0x45545257 // "WRTE"
    case stls = 0x534c5453 // "STLS"
}

enum ADBAuthType: UInt32, Equatable, Sendable {
    case token = 1
    case signature = 2
    case rsaPublicKey = 3
}

struct ADBDeviceBanner: Equatable, Sendable {
    let raw: String
    let state: String
    let properties: [String: String]
    let features: [String]

    var model: String? { properties["ro.product.model"] }
    var product: String? { properties["ro.product.name"] }
    var device: String? { properties["ro.product.device"] }

    var displayName: String {
        let parts = [model, product, device].compactMap { value -> String? in
            guard let value, !value.isEmpty else { return nil }
            return value
        }
        return parts.isEmpty ? state : parts.joined(separator: " / ")
    }

    init(payload: Data) {
        let trimmed = payload.last == 0 ? payload.dropLast() : payload[...]
        let rawString = String(decoding: trimmed, as: UTF8.self)
        self.raw = rawString

        let sections = rawString.components(separatedBy: "::")
        self.state = sections.first?.isEmpty == false ? sections[0] : "device"

        var props: [String: String] = [:]
        var feats: [String] = []
        if sections.count >= 2 {
            let detail = sections.dropFirst().joined(separator: "::")
            for item in detail.split(separator: ";") {
                let pair = item.split(separator: "=", maxSplits: 1)
                guard pair.count == 2 else { continue }
                let key = String(pair[0])
                let value = String(pair[1])
                if key == "features" {
                    feats = value.split(separator: ",").map(String.init)
                } else {
                    props[key] = value
                }
            }
        }
        self.properties = props
        self.features = feats
    }
}

struct ADBMessage: Equatable, Sendable {
    static let headerSize = 24
    static let legacyVersion: UInt32 = 0x01000000
    static let skipChecksumVersion: UInt32 = 0x01000001
    static let defaultMaxData: UInt32 = 256 * 1024
    static let maxIncomingPayload = 1024 * 1024

    enum CodecError: LocalizedError, Equatable {
        case invalidHeader
        case unknownCommand(UInt32)
        case payloadTooLarge(Int)
        case payloadLengthMismatch
        case invalidChecksum

        var errorDescription: String? {
            switch self {
            case .invalidHeader: return "收到无效的 ADB 帧头。"
            case .unknownCommand(let raw): return String(format: "收到未识别的 ADB 命令 0x%08x。", raw)
            case .payloadTooLarge(let count): return "ADB 数据帧超出允许大小（\(count) 字节）。"
            case .payloadLengthMismatch: return "ADB 数据长度与帧头不一致。"
            case .invalidChecksum: return "ADB 数据帧校验失败。"
            }
        }
    }

    struct Header: Equatable, Sendable {
        let command: ADBCommand
        let arg0: UInt32
        let arg1: UInt32
        let dataLength: Int
        let dataChecksum: UInt32

        init(data: Data) throws {
            guard data.count == ADBMessage.headerSize else {
                throw CodecError.invalidHeader
            }
            let bytes = Array(data)
            func readWord(_ offset: Int) -> UInt32 {
                UInt32(bytes[offset])
                    | (UInt32(bytes[offset + 1]) << 8)
                    | (UInt32(bytes[offset + 2]) << 16)
                    | (UInt32(bytes[offset + 3]) << 24)
            }
            let rawCommand = readWord(0)
            let magic = readWord(20)
            guard magic == ~rawCommand else {
                throw CodecError.invalidHeader
            }
            guard let command = ADBCommand(rawValue: rawCommand) else {
                throw CodecError.unknownCommand(rawCommand)
            }
            let length = readWord(12)
            guard length <= UInt32(ADBMessage.maxIncomingPayload) else {
                throw CodecError.payloadTooLarge(Int(length))
            }
            self.command = command
            self.arg0 = readWord(4)
            self.arg1 = readWord(8)
            self.dataLength = Int(length)
            self.dataChecksum = readWord(16)
        }
    }

    let command: ADBCommand
    let arg0: UInt32
    let arg1: UInt32
    let payload: Data

    init(command: ADBCommand, arg0: UInt32, arg1: UInt32, payload: Data = Data()) {
        self.command = command
        self.arg0 = arg0
        self.arg1 = arg1
        self.payload = payload
    }

    static func decode(header: Header, payload: Data, protocolVersion: UInt32 = legacyVersion) throws -> ADBMessage {
        guard payload.count == header.dataLength else {
            throw CodecError.payloadLengthMismatch
        }
        let allowsZeroChecksum = header.dataChecksum == 0 && (
            protocolVersion >= skipChecksumVersion
                || (header.command == .cnxn && header.arg0 >= skipChecksumVersion)
                || header.command == .auth
        )
        if !allowsZeroChecksum && Self.checksum(payload) != header.dataChecksum {
            throw CodecError.invalidChecksum
        }
        return ADBMessage(command: header.command, arg0: header.arg0, arg1: header.arg1, payload: payload)
    }

    func encode(skipChecksum: Bool = false) -> Data {
        let sum = skipChecksum ? 0 : Self.checksum(payload)
        let words: [UInt32] = [
            command.rawValue,
            arg0,
            arg1,
            UInt32(payload.count),
            sum,
            ~command.rawValue,
        ]
        var data = Data(capacity: Self.headerSize + payload.count)
        for word in words {
            var le = word.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        data.append(payload)
        return data
    }

    static func checksum(_ payload: Data) -> UInt32 {
        payload.reduce(UInt32(0)) { $0 &+ UInt32($1) }
    }

    // MARK: - Convenience Builders

    static func connect(
        version: UInt32 = skipChecksumVersion,
        maxData: UInt32 = defaultMaxData,
        banner: String = "host::features=shell_v2,cmd,stat_v2"
    ) -> ADBMessage {
        ADBMessage(command: .cnxn, arg0: version, arg1: maxData, payload: Data((banner + "\0").utf8))
    }

    static func authSignature(_ signature: Data) -> ADBMessage {
        ADBMessage(command: .auth, arg0: ADBAuthType.signature.rawValue, arg1: 0, payload: signature)
    }

    static func authPublicKey(_ adbPublicKeyPayload: Data) -> ADBMessage {
        ADBMessage(command: .auth, arg0: ADBAuthType.rsaPublicKey.rawValue, arg1: 0, payload: adbPublicKeyPayload)
    }

    static func open(localId: UInt32, destination: String) -> ADBMessage {
        ADBMessage(command: .open, arg0: localId, arg1: 0, payload: Data((destination + "\0").utf8))
    }

    static func okay(localId: UInt32, remoteId: UInt32) -> ADBMessage {
        ADBMessage(command: .okay, arg0: localId, arg1: remoteId)
    }

    static func write(localId: UInt32, remoteId: UInt32, payload: Data) -> ADBMessage {
        ADBMessage(command: .wrte, arg0: localId, arg1: remoteId, payload: payload)
    }

    static func close(localId: UInt32, remoteId: UInt32) -> ADBMessage {
        ADBMessage(command: .clse, arg0: localId, arg1: remoteId)
    }
}

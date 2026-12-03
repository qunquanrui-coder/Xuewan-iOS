import Foundation

enum ADBHandshake {
    static let headerSize = 24
    static let maxPayload = 4096
    private static let connect: UInt32 = 0x4e584e43
    private static let auth: UInt32 = 0x48545541
    private static let startTLS: UInt32 = 0x534c5453
    private static let legacyVersion: UInt32 = 0x01000000
    private static let skipChecksumVersion: UInt32 = 0x01000001

    enum Reply: Equatable {
        case connected(version: UInt32)
        case authorizationRequired
        case tlsRequired
    }

    enum FrameError: LocalizedError, Equatable {
        case invalidHeader, invalidPayload, unexpectedReply, invalidChecksum

        var errorDescription: String? {
            switch self {
            case .invalidHeader: return "收到无效或过长的 ADB 帧头。"
            case .invalidPayload: return "ADB 数据长度和帧头不一致。"
            case .unexpectedReply: return "对端返回了未识别的握手消息。"
            case .invalidChecksum: return "ADB 响应校验失败。"
            }
        }
    }

    struct Header {
        fileprivate let command: UInt32
        fileprivate let argument0: UInt32
        fileprivate let argument1: UInt32
        let payloadLength: Int
        fileprivate let checksum: UInt32

        init(_ data: Data) throws {
            guard data.count == ADBHandshake.headerSize else { throw FrameError.invalidHeader }
            let bytes = Array(data)
            func word(_ index: Int) -> UInt32 {
                UInt32(bytes[index]) | (UInt32(bytes[index + 1]) << 8)
                    | (UInt32(bytes[index + 2]) << 16) | (UInt32(bytes[index + 3]) << 24)
            }
            let command = word(0)
            let length = word(12)
            guard word(20) == ~command, length <= UInt32(ADBHandshake.maxPayload) else {
                throw FrameError.invalidHeader
            }
            self.command = command
            argument0 = word(4)
            argument1 = word(8)
            payloadLength = Int(length)
            checksum = word(16)
        }
    }

    static let request: Data = {
        let banner = Data("host::\0".utf8)
        let words = [connect, legacyVersion, UInt32(maxPayload), UInt32(banner.count), sum(banner), ~connect]
        var data = Data()
        for word in words {
            var littleEndian = word.littleEndian
            withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(banner)
        return data
    }()

    static func classify(_ header: Header, payload: Data) throws -> Reply {
        guard payload.count == header.payloadLength else { throw FrameError.invalidPayload }
        let reply: Reply
        switch header.command {
        case connect where [legacyVersion, skipChecksumVersion].contains(header.argument0) && header.argument1 != 0:
            reply = .connected(version: header.argument0)
        case auth where header.argument0 == 1 && header.argument1 == 0 && payload.count == 20:
            reply = .authorizationRequired
        case startTLS where payload.isEmpty:
            reply = .tlsRequired
        default:
            throw FrameError.unexpectedReply
        }
        let noChecksum = header.command == connect && header.argument0 == skipChecksumVersion && header.checksum == 0
        guard noChecksum || sum(payload) == header.checksum else { throw FrameError.invalidChecksum }
        return reply
    }

    private static func sum(_ payload: Data) -> UInt32 {
        payload.reduce(0) { $0 + UInt32($1) }
    }
}

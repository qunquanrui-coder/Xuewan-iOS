import Foundation

enum ADBRSAPublicKey {
    static let modulusBits = 2048
    static let modulusBytes = modulusBits / 8       // 256
    static let modulusWords = modulusBytes / 4      // 64
    static let encodedStructSize = 4 + 4 + modulusBytes + modulusBytes + 4 // 524

    enum KeyError: LocalizedError, Equatable {
        case invalidDER
        case unsupportedModulusLength(Int)
        case invalidModulus
        case unsupportedExponent

        var errorDescription: String? {
            switch self {
            case .invalidDER: return "无法解析 RSA 公钥格式。"
            case .unsupportedModulusLength(let count): return "仅支持 2048 位 RSA 公钥（实际 \(count * 8) 位）。"
            case .invalidModulus: return "RSA 模数无效。"
            case .unsupportedExponent: return "RSA 公钥指数超出支持范围。"
            }
        }
    }

    /// Parses PKCS#1 DER RSAPublicKey (`SEQUENCE { INTEGER modulus, INTEGER publicExponent }`).
    static func parsePKCS1DER(_ der: Data) throws -> (modulus: Data, exponent: UInt32) {
        let bytes = Array(der)
        var offset = 0

        func readLength() throws -> Int {
            guard offset < bytes.count else { throw KeyError.invalidDER }
            let first = bytes[offset]
            offset += 1
            if first & 0x80 == 0 {
                return Int(first)
            }
            let count = Int(first & 0x7f)
            guard count >= 1, count <= 4, offset + count <= bytes.count else {
                throw KeyError.invalidDER
            }
            var length = 0
            for _ in 0..<count {
                length = (length << 8) | Int(bytes[offset])
                offset += 1
            }
            return length
        }

        func readInteger() throws -> Data {
            guard offset < bytes.count, bytes[offset] == 0x02 else {
                throw KeyError.invalidDER
            }
            offset += 1
            let length = try readLength()
            guard length > 0, offset + length <= bytes.count else {
                throw KeyError.invalidDER
            }
            var slice = bytes[offset..<(offset + length)]
            offset += length
            while slice.count > 1 && slice.first == 0x00 {
                slice = slice.dropFirst()
            }
            return Data(slice)
        }

        guard offset < bytes.count, bytes[offset] == 0x30 else {
            throw KeyError.invalidDER
        }
        offset += 1
        let seqLength = try readLength()
        guard offset + seqLength <= bytes.count else {
            throw KeyError.invalidDER
        }

        let modulus = try readInteger()
        let exponentData = try readInteger()
        guard exponentData.count <= 4 else {
            throw KeyError.unsupportedExponent
        }
        var exponent: UInt32 = 0
        for byte in exponentData {
            exponent = (exponent << 8) | UInt32(byte)
        }
        guard exponent >= 3 else {
            throw KeyError.unsupportedExponent
        }
        return (modulus, exponent)
    }

    /// Encodes a 2048-bit RSA modulus (big-endian) and exponent into AOSP's 524-byte `RSAPublicKey` binary struct.
    static func encodeStruct(modulusBigEndian: Data, exponent: UInt32) throws -> Data {
        var modBytes = Array(modulusBigEndian)
        while modBytes.count > modulusBytes && modBytes.first == 0 {
            modBytes.removeFirst()
        }
        guard modBytes.count == modulusBytes else {
            throw KeyError.unsupportedModulusLength(modBytes.count)
        }
        // Convert big-endian bytes to 64 little-endian UInt32 words (word 0 = least significant).
        var nWords = [UInt32](repeating: 0, count: modulusWords)
        for i in 0..<modulusWords {
            let byteOffset = modulusBytes - 4 * (i + 1)
            nWords[i] = (UInt32(modBytes[byteOffset]) << 24)
                | (UInt32(modBytes[byteOffset + 1]) << 16)
                | (UInt32(modBytes[byteOffset + 2]) << 8)
                | UInt32(modBytes[byteOffset + 3])
        }
        guard nWords[0] & 1 == 1 else {
            throw KeyError.invalidModulus
        }

        // n0inv = -1 / n[0] mod 2^32 using Newton-Raphson inversion mod 2^32.
        let n0 = nWords[0]
        var inv: UInt32 = 1
        for _ in 0..<5 {
            inv = inv &* (2 &- n0 &* inv)
        }
        let n0inv: UInt32 = 0 &- inv

        // rr = (2^2048)^2 mod N = 2^4096 mod N via shift-and-subtract.
        var rr = [UInt32](repeating: 0, count: modulusWords)
        rr[0] = 1
        for _ in 0..<(modulusBits * 2) {
            var carry: UInt32 = 0
            for i in 0..<modulusWords {
                let nextCarry = rr[i] >> 31
                rr[i] = (rr[i] << 1) | carry
                carry = nextCarry
            }
            if carry != 0 || isGreaterOrEqual(rr, nWords) {
                subtractInPlace(&rr, nWords)
            }
        }

        var out = Data(capacity: encodedStructSize)
        appendLE32(&out, UInt32(modulusWords))
        appendLE32(&out, n0inv)
        for word in nWords { appendLE32(&out, word) }
        for word in rr { appendLE32(&out, word) }
        appendLE32(&out, exponent)
        return out
    }

    /// Formats the null-terminated ADB AUTH RSAPUBLICKEY payload (`<base64> <comment>\0`).
    static func formatPayload(pkcs1PublicKeyDER: Data, comment: String = "xuewan-ios@iphone") throws -> Data {
        let (modulus, exponent) = try parsePKCS1DER(pkcs1PublicKeyDER)
        let rawStruct = try encodeStruct(modulusBigEndian: modulus, exponent: exponent)
        let encoded = rawStruct.base64EncodedString()
        return Data("\(encoded) \(comment)\0".utf8)
    }

    // MARK: - Fixed-Width 2048-bit Unsigned Helpers

    private static func isGreaterOrEqual(_ a: [UInt32], _ b: [UInt32]) -> Bool {
        for i in stride(from: modulusWords - 1, through: 0, by: -1) {
            if a[i] != b[i] {
                return a[i] > b[i]
            }
        }
        return true
    }

    private static func subtractInPlace(_ a: inout [UInt32], _ b: [UInt32]) {
        var borrow: UInt64 = 0
        for i in 0..<modulusWords {
            let lhs = UInt64(a[i])
            let rhs = UInt64(b[i]) + borrow
            if lhs >= rhs {
                a[i] = UInt32(lhs - rhs)
                borrow = 0
            } else {
                a[i] = UInt32((UInt64(1) << 32) + lhs - rhs)
                borrow = 1
            }
        }
    }

    private static func appendLE32(_ data: inout Data, _ value: UInt32) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}

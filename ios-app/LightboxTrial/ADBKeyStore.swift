import CryptoKit
import Foundation
import Security

enum ADBKeyStore {
    private static let keyTag = Data("com.qunquanrui.xuewantrial.adb.rsa2048".utf8)

    struct Identity: @unchecked Sendable {
        let privateKey: SecKey
        let adbPublicKeyPayload: Data
        let sha256Fingerprint: String
        let persistedInKeychain: Bool

        var colonFingerprint: String {
            stride(from: 0, to: sha256Fingerprint.count, by: 2).map { index in
                let start = sha256Fingerprint.index(sha256Fingerprint.startIndex, offsetBy: index)
                let end = sha256Fingerprint.index(start, offsetBy: min(2, sha256Fingerprint.distance(from: start, to: sha256Fingerprint.endIndex)))
                return String(sha256Fingerprint[start..<end]).uppercased()
            }.joined(separator: ":")
        }
    }

    enum StoreError: LocalizedError {
        case keyGenerationFailed(String)
        case publicKeyUnavailable
        case signingFailed(String)

        var errorDescription: String? {
            switch self {
            case .keyGenerationFailed(let detail): return "无法生成 ADB RSA 密钥：\(detail)"
            case .publicKeyUnavailable: return "无法导出 ADB RSA 公钥。"
            case .signingFailed(let detail): return "ADB 认证签名失败：\(detail)"
            }
        }
    }

    static func loadOrCreateIdentity() throws -> Identity {
        if let existing = loadExistingKey() {
            return try buildIdentity(from: existing, persisted: true)
        }
        return try createIdentity()
    }

    static func resetIdentity() throws -> Identity {
        deleteExistingKey()
        return try createIdentity()
    }

    static func signToken(_ token: Data, with identity: Identity) throws -> Data {
        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(
            identity.privateKey,
            .rsaSignatureDigestPKCS1v15SHA1,
            token as CFData,
            &error
        ) as Data? else {
            let reason = error?.takeRetainedValue().localizedDescription ?? "未知签名错误"
            throw StoreError.signingFailed(reason)
        }
        return signature
    }

    private static func loadExistingKey() -> SecKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: keyTag,
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecReturnRef as String: true,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let item else { return nil }
        return (item as! SecKey)
    }

    private static func deleteExistingKey() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: keyTag,
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
        ]
        SecItemDelete(query as CFDictionary)
    }

    private static func createIdentity() throws -> Identity {
        let persistentAttributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: ADBRSAPublicKey.modulusBits,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: keyTag,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ],
        ]
        var error: Unmanaged<CFError>?
        if let key = SecKeyCreateRandomKey(persistentAttributes as CFDictionary, &error) {
            return try buildIdentity(from: key, persisted: true)
        }

        // Fallback to an ephemeral in-memory key if Keychain entitlements are unavailable.
        let ephemeralAttributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: ADBRSAPublicKey.modulusBits,
        ]
        var fallbackError: Unmanaged<CFError>?
        guard let ephemeralKey = SecKeyCreateRandomKey(ephemeralAttributes as CFDictionary, &fallbackError) else {
            let reason = fallbackError?.takeRetainedValue().localizedDescription
                ?? error?.takeRetainedValue().localizedDescription
                ?? "未知错误"
            throw StoreError.keyGenerationFailed(reason)
        }
        return try buildIdentity(from: ephemeralKey, persisted: false)
    }

    private static func buildIdentity(from privateKey: SecKey, persisted: Bool) throws -> Identity {
        guard let publicKey = SecKeyCopyPublicKey(privateKey) else {
            throw StoreError.publicKeyUnavailable
        }
        var error: Unmanaged<CFError>?
        guard let der = SecKeyCopyExternalRepresentation(publicKey, &error) as Data? else {
            throw StoreError.publicKeyUnavailable
        }
        let payload = try ADBRSAPublicKey.formatPayload(pkcs1PublicKeyDER: der, comment: "xuewan-ios@iphone")
        // Compute SHA-256 of the raw 524-byte ADB public key struct (matches Android debugging dialog fingerprint).
        let (modulus, exponent) = try ADBRSAPublicKey.parsePKCS1DER(der)
        let rawStruct = try ADBRSAPublicKey.encodeStruct(modulusBigEndian: modulus, exponent: exponent)
        let digest = SHA256.hash(data: rawStruct).map { String(format: "%02x", $0) }.joined()
        return Identity(
            privateKey: privateKey,
            adbPublicKeyPayload: payload,
            sha256Fingerprint: digest,
            persistedInKeychain: persisted
        )
    }
}

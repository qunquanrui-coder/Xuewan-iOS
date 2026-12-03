import CryptoKit
import Foundation
import Security
import UIKit

final class MobileSecureKeychain {
    static let shared = MobileSecureKeychain()

    private let service = "com.qunquanrui.xuewantrial.mobile.v2"
    private let identityAccount = "install_identity_v2"
    private let sessionAccount = "account_session_v2"
    private let vehicleAccount = "bound_vehicle_v2"

    func loadOrCreateIdentity() -> MobileInstallIdentity {
        if let data = read(account: identityAccount),
           let decoded = try? JSONDecoder().decode(MobileInstallIdentity.self, from: data),
           !decoded.installId.isEmpty,
           decoded.installSecret.count == 43 {
            return decoded
        }

        let installId = UUID().uuidString.lowercased()
        var secretBytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, secretBytes.count, &secretBytes)
        let secret = Data(secretBytes)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")

        let bundleId = Bundle.main.bundleIdentifier ?? "com.qunquanrui.xuewantrial"
        let vendorId = UIDevice.current.identifierForVendor?.uuidString ?? installId
        let hashInput = "LIGHTBOX-MOBILE-V2\n\(bundleId)\n\(vendorId)"
        let digest = SHA256.hash(data: Data(hashInput.utf8))
        let stableHash = digest.map { String(format: "%02x", $0) }.joined()

        let identity = MobileInstallIdentity(
            installId: installId,
            installSecret: secret,
            stableDeviceHash: stableHash
        )
        if let encoded = try? JSONEncoder().encode(identity) {
            write(encoded, account: identityAccount)
        }
        return identity
    }

    func loadAccountSession() -> MobileAccountSession? {
        guard let data = read(account: sessionAccount) else { return nil }
        return try? JSONDecoder().decode(MobileAccountSession.self, from: data)
    }

    func saveAccountSession(_ session: MobileAccountSession?) {
        if let session, let data = try? JSONEncoder().encode(session) {
            write(data, account: sessionAccount)
        } else {
            delete(account: sessionAccount)
        }
    }

    func loadBoundVehicle() -> BoundVehicle? {
        guard let data = read(account: vehicleAccount) else { return nil }
        return try? JSONDecoder().decode(BoundVehicle.self, from: data)
    }

    func saveBoundVehicle(_ vehicle: BoundVehicle?) {
        if let vehicle, let data = try? JSONEncoder().encode(vehicle) {
            write(data, account: vehicleAccount)
        } else {
            delete(account: vehicleAccount)
        }
    }

    private func read(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    private func write(_ data: Data, account: String) {
        delete(account: account)
        let attrs: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data
        ]
        _ = SecItemAdd(attrs as CFDictionary, nil)
    }

    private func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

actor MobileAPIClient {
    static let shared = MobileAPIClient()

    private let baseURLs = [
        "https://api.xuewan.uk/api/mobile/v2"
    ]

    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()

    func ensureValidSession() async throws -> MobileAccountSession {
        let now = Int64(Date().timeIntervalSince1970)
        if let cached = MobileSecureKeychain.shared.loadAccountSession() {
            if cached.isAccessValid(now: now, leeway: 60) {
                return cached
            }
            if cached.isRefreshValid(now: now) {
                do {
                    let refreshed = try await refreshSession(refreshToken: cached.refreshToken)
                    MobileSecureKeychain.shared.saveAccountSession(refreshed)
                    return refreshed
                } catch let error as MobileAPIError where error.httpStatus == 401 {
                    // Fall through to re-authenticate with persisted install identity.
                }
            }
        }
        let fresh = try await authenticateDevice()
        MobileSecureKeychain.shared.saveAccountSession(fresh)
        return fresh
    }

    func confirmPairing(ticket: String) async throws -> BoundVehicle {
        let account = try await ensureValidSession()
        let raw = try await requestJSON(
            method: "POST",
            path: "/pairing/confirm",
            body: ["ticket": ticket],
            bearerToken: account.accessToken
        )
        guard let dict = raw as? [String: Any],
              let vehicle = BoundVehicle.parse(from: dict)
        else {
            throw MobileAPIError(httpStatus: 200, code: "INVALID_RESPONSE", serverMessage: "车辆绑定返回数据格式错误")
        }
        MobileSecureKeychain.shared.saveBoundVehicle(vehicle)
        return vehicle
    }

    func fetchBoundVehicles() async throws -> [BoundVehicle] {
        let account = try await ensureValidSession()
        let raw = try await requestJSON(
            method: "GET",
            path: "/vehicles",
            body: nil,
            bearerToken: account.accessToken
        )
        guard let list = raw as? [[String: Any]] else {
            throw MobileAPIError(httpStatus: 200, code: "INVALID_RESPONSE", serverMessage: "车辆列表数据格式错误")
        }
        return list.compactMap { BoundVehicle.parse(from: $0) }
    }

    func syncBoundVehicle(_ current: BoundVehicle) async throws -> BoundVehicle {
        let vehicles = try await fetchBoundVehicles()
        if let matched = vehicles.first(where: { $0.bindingId == current.bindingId }) {
            MobileSecureKeychain.shared.saveBoundVehicle(matched)
            return matched
        }
        throw MobileAPIError(httpStatus: 404, code: "NO_BINDING", serverMessage: "车辆绑定不存在或已在车机侧移除")
    }

    func unbindVehicle(_ vehicle: BoundVehicle) async throws {
        let account = try await ensureValidSession()
        let encodedId = encodePathSegment(vehicle.bindingId)
        _ = try await requestJSON(
            method: "DELETE",
            path: "/vehicles/\(encodedId)",
            body: nil,
            bearerToken: account.accessToken
        )
        MobileSecureKeychain.shared.saveBoundVehicle(nil)
    }

    func requestRTCSession(bindingId: String, purpose: String, quality: Int) async throws -> (ticket: RTCSessionTicket, bearerToken: String) {
        let account = try await ensureValidSession()
        let encodedId = encodePathSegment(bindingId)
        let raw = try await requestJSON(
            method: "POST",
            path: "/vehicles/\(encodedId)/rtc-session",
            body: [
                "purpose": purpose,
                "quality": quality
            ],
            bearerToken: account.accessToken
        )
        guard let dict = raw as? [String: Any] else {
            throw MobileAPIError(httpStatus: 200, code: "INVALID_RESPONSE", serverMessage: "安全会话响应格式错误")
        }
        let ticket = try RTCSessionTicket.parse(
            from: dict,
            bindingId: bindingId,
            requestedPurpose: purpose,
            requestedQuality: quality
        )
        return (ticket, account.accessToken)
    }

    private func authenticateDevice() async throws -> MobileAccountSession {
        let identity = MobileSecureKeychain.shared.loadOrCreateIdentity()
        let rawDeviceName = await MainActor.run { UIDevice.current.name }
        let trimmedName = String(rawDeviceName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(48))
        let deviceName = trimmedName.isEmpty ? "iPhone" : trimmedName

        let body: [String: Any] = [
            "install_id": identity.installId,
            "install_secret": identity.installSecret,
            "stable_device_hash": identity.stableDeviceHash,
            "device_name": deviceName,
            "platform": "ios"
        ]
        let raw = try await requestJSON(method: "POST", path: "/auth/device", body: body, bearerToken: nil)
        guard let dict = raw as? [String: Any] else {
            throw MobileAPIError(httpStatus: 200, code: "INVALID_RESPONSE", serverMessage: "设备身份认证响应格式错误")
        }
        return try MobileAccountSession.parse(from: dict)
    }

    private func refreshSession(refreshToken: String) async throws -> MobileAccountSession {
        let raw = try await requestJSON(
            method: "POST",
            path: "/auth/refresh",
            body: ["refresh_token": refreshToken],
            bearerToken: nil
        )
        guard let dict = raw as? [String: Any] else {
            throw MobileAPIError(httpStatus: 200, code: "INVALID_RESPONSE", serverMessage: "令牌刷新响应格式错误")
        }
        return try MobileAccountSession.parse(from: dict)
    }

    private func requestJSON(
        method: String,
        path: String,
        body: [String: Any]?,
        bearerToken: String?
    ) async throws -> Any {
        var lastError: Error?
        for base in baseURLs {
            guard let url = URL(string: base + path) else { continue }
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            if let bearerToken, !bearerToken.isEmpty {
                request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
            }
            if let body {
                request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
            }

            do {
                let (data, response) = try await session.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? -1
                return try MobileAPIEnvelope.unwrapData(from: data, httpStatus: status)
            } catch let apiError as MobileAPIError {
                throw apiError
            } catch {
                lastError = error
            }
        }
        throw lastError ?? MobileAPIError(httpStatus: -1, code: "NETWORK", serverMessage: "网络暂时不可用")
    }

    private func encodePathSegment(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

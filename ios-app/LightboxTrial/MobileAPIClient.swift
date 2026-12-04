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
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 35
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
                } catch let error as MobileAPIError where (400..<500).contains(error.httpStatus) {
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
              let vehicle = BoundVehicle.parse(from: dict) ?? (dict["vehicle"] as? [String: Any]).flatMap({ BoundVehicle.parse(from: $0) })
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
        guard let list = MobileAPIEnvelope.extractObjectList(raw) else {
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

    // MARK: - Community Announcements, Pedestrian Alert & Feedback

    func fetchOfficialAnnouncements() async throws -> [CommunityAnnouncement] {
        let account = try await ensureValidSession()
        let raw = try await requestJSON(
            method: "GET",
            path: "/community/announcements?limit=50&include_renewals=true",
            body: nil,
            bearerToken: account.accessToken
        )
        guard let dict = raw as? [String: Any] else {
            return []
        }
        return CommunityAnnouncement.parseAllMessages(from: dict)
    }

    func fetchPedestrianAlert(bindingId: String) async throws -> PedestrianAlertState {
        let account = try await ensureValidSession()
        let encodedId = encodePathSegment(bindingId)
        let raw = try await requestJSON(
            method: "GET",
            path: "/vehicles/\(encodedId)/pedestrian-alert",
            body: nil,
            bearerToken: account.accessToken
        )
        guard let dict = raw as? [String: Any] else {
            throw MobileAPIError(httpStatus: 200, code: "INVALID_RESPONSE", serverMessage: "行人预警配置格式无效")
        }
        return PedestrianAlertState.parse(from: dict)
    }

    func updatePedestrianAlert(bindingId: String, payload: [String: Any]) async throws -> PedestrianAlertState {
        let account = try await ensureValidSession()
        let encodedId = encodePathSegment(bindingId)
        let raw = try await requestJSON(
            method: "POST",
            path: "/vehicles/\(encodedId)/pedestrian-alert",
            body: payload,
            bearerToken: account.accessToken
        )
        guard let dict = raw as? [String: Any] else {
            throw MobileAPIError(httpStatus: 200, code: "INVALID_RESPONSE", serverMessage: "行人预警保存返回格式无效")
        }
        return PedestrianAlertState.parse(from: dict)
    }

    func submitFeedback(
        bindingId: String,
        module: FeedbackModule,
        description: String,
        jpegImages: [Data]
    ) async throws -> String {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw MobileAPIError(httpStatus: 400, code: "EMPTY", serverMessage: "请填写问题描述或建议内容")
        }
        guard jpegImages.count <= 3 else {
            throw MobileAPIError(httpStatus: 400, code: "TOO_MANY_IMAGES", serverMessage: "最多添加 3 张图片")
        }

        let account = try await ensureValidSession()
        let encodedId = encodePathSegment(bindingId)
        var imageIds: [String] = []

        for imageData in jpegImages {
            let digest = SHA256.hash(data: imageData)
            let shaHex = digest.map { String(format: "%02x", $0) }.joined()
            let prepRaw = try await requestJSON(
                method: "POST",
                path: "/vehicles/\(encodedId)/feedback/images/prepare",
                body: [
                    "content_type": "image/jpeg",
                    "file_size": imageData.count,
                    "sha256": shaHex
                ],
                bearerToken: account.accessToken
            )
            guard let prep = prepRaw as? [String: Any],
                  let uploadURLStr = prep["upload_url"] as? String,
                  let uploadURL = URL(string: uploadURLStr),
                  let imageId = MobileAPIEnvelope.extractIdentifier(prep["image_id"])
            else {
                throw MobileAPIError(httpStatus: 200, code: "INVALID_PREPARE", serverMessage: "图片上传地址无效")
            }

            var putReq = URLRequest(url: uploadURL)
            putReq.httpMethod = "PUT"
            putReq.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
            if let headers = prep["headers"] as? [String: Any] {
                for (name, value) in headers {
                    putReq.setValue("\(value)", forHTTPHeaderField: name)
                }
            }
            putReq.httpBody = imageData

            let (_, putResp) = try await session.data(for: putReq)
            let putStatus = (putResp as? HTTPURLResponse)?.statusCode ?? -1
            guard (200..<300).contains(putStatus) else {
                throw MobileAPIError(httpStatus: putStatus, code: "UPLOAD_FAILED", serverMessage: "图片上传失败（HTTP \(putStatus)）")
            }
            imageIds.append(imageId)
        }

        let submitRaw = try await requestJSON(
            method: "POST",
            path: "/vehicles/\(encodedId)/feedback",
            body: [
                "module": module.rawValue,
                "description": trimmed,
                "image_ids": imageIds
            ],
            bearerToken: account.accessToken
        )
        guard let submitDict = submitRaw as? [String: Any],
              let feedbackId = MobileAPIEnvelope.extractIdentifier(submitDict["id"] ?? submitDict["feedback_id"])
        else {
            throw MobileAPIError(httpStatus: 200, code: "INVALID_RESPONSE", serverMessage: "反馈提交回执格式无效")
        }
        return feedbackId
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
        guard let bearerToken, !bearerToken.isEmpty else {
            return try await performRequest(method: method, path: path, body: body, bearerToken: nil)
        }
        // Always prefer the most recently persisted access token (a previous call may have rotated it).
        let latest = MobileSecureKeychain.shared.loadAccountSession()?.accessToken ?? bearerToken
        do {
            return try await performRequest(method: method, path: path, body: body, bearerToken: latest)
        } catch let error as MobileAPIError where error.httpStatus == 401 {
            // Token revoked server-side or device clock skew: refresh / re-authenticate once and retry.
            let fresh = try await forceReauthenticate()
            return try await performRequest(method: method, path: path, body: body, bearerToken: fresh.accessToken)
        }
    }

    private func forceReauthenticate() async throws -> MobileAccountSession {
        if let cached = MobileSecureKeychain.shared.loadAccountSession(), cached.isRefreshValid() {
            do {
                let refreshed = try await refreshSession(refreshToken: cached.refreshToken)
                MobileSecureKeychain.shared.saveAccountSession(refreshed)
                return refreshed
            } catch let error as MobileAPIError where (400..<500).contains(error.httpStatus) {
                // Refresh token rejected: fall through to device re-authentication.
            }
        }
        let fresh = try await authenticateDevice()
        MobileSecureKeychain.shared.saveAccountSession(fresh)
        return fresh
    }

    private func performRequest(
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

            for attempt in 0..<2 {
                do {
                    let (data, response) = try await session.data(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? -1
                    return try MobileAPIEnvelope.unwrapData(from: data, httpStatus: status)
                } catch let apiError as MobileAPIError {
                    throw apiError
                } catch {
                    let nsError = error as NSError
                    let isTransientTimeout = nsError.domain == NSURLErrorDomain
                        && (nsError.code == NSURLErrorTimedOut || nsError.code == NSURLErrorNetworkConnectionLost)
                    if attempt == 0 && isTransientTimeout {
                        try? await Task.sleep(nanoseconds: 600_000_000)
                        continue
                    }
                    if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorTimedOut {
                        lastError = MobileAPIError(
                            httpStatus: -1,
                            code: "TIMEOUT",
                            serverMessage: "连接云端超时（若手机正连着无外网的车机热点，请切回 5G 或家庭 Wi-Fi 后重试）"
                        )
                    } else if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorNotConnectedToInternet {
                        lastError = MobileAPIError(
                            httpStatus: -1,
                            code: "OFFLINE",
                            serverMessage: "当前无可用外网连接，请检查 5G 或 Wi-Fi 网络后重试"
                        )
                    } else {
                        lastError = error
                    }
                    break
                }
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

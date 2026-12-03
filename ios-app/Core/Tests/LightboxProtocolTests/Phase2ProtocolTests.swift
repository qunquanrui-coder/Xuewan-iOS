import XCTest
@testable import LightboxProtocol

final class Phase2ProtocolTests: XCTestCase {
    // MARK: - Dashcam QR & JSON Tests

    func testDashcamQRCustomSchemeValid() {
        let ep = DashcamLanEndpoint.parse(qrString: "lightbox://dashcam/connect?v=1&host=192.168.43.1&port=18080")
        XCTAssertEqual(ep, DashcamLanEndpoint(host: "192.168.43.1", port: 18080))
        XCTAssertEqual(ep?.filesListURL?.absoluteString, "http://192.168.43.1:18080/v1/files")
        XCTAssertEqual(ep?.fileURL(videoId: "abcdef12", download: false)?.absoluteString, "http://192.168.43.1:18080/v1/file/abcdef12")
        XCTAssertEqual(ep?.fileURL(videoId: "abcdef12", download: true)?.absoluteString, "http://192.168.43.1:18080/v1/file/abcdef12?download=1")
    }

    func testDashcamQRHttpSchemeValid() {
        let ep = DashcamLanEndpoint.parse(qrString: "http://172.20.10.1:8899/dashcam?v=1")
        XCTAssertEqual(ep, DashcamLanEndpoint(host: "172.20.10.1", port: 8899))
    }

    func testDashcamQRRejectsPublicIPAndInvalidParams() {
        XCTAssertNil(DashcamLanEndpoint.parse(qrString: "http://8.8.8.8:8080/dashcam?v=1"))
        XCTAssertNil(DashcamLanEndpoint.parse(qrString: "lightbox://dashcam/connect?v=2&host=192.168.1.1&port=8080"))
        XCTAssertNil(DashcamLanEndpoint.parse(qrString: "lightbox://dashcam/connect?v=1&host=192.168.1.1&port=70000"))
        XCTAssertNil(DashcamLanEndpoint.parse(qrString: "http://192.168.01.1:8080/dashcam?v=1"))
    }

    func testDashcamFilesJSONParsing() throws {
        let json = """
        {
          "files": [
            {"id": "0123456789abcdef", "name": "20261203_front.mp4", "size": 52428800, "modifiedAt": 1796300000000, "source": "紧急录像"},
            {"id": "BAD_ID!", "name": "ignored.mp4", "size": 100, "modifiedAt": 100},
            {"id": "deadbeef", "name": "20261203_loop.mp4", "size": 10485760, "modifiedAt": 1796310000000}
          ]
        }
        """.data(using: .utf8)!

        let items = try DashcamVideoItem.parseFilesResponse(json)
        XCTAssertEqual(items.count, 2)
        // Sorted newest first
        XCTAssertEqual(items[0].id, "deadbeef")
        XCTAssertEqual(items[0].source, "行车录像")
        XCTAssertEqual(items[1].id, "0123456789abcdef")
        XCTAssertEqual(items[1].source, "紧急录像")
        XCTAssertNotNil(items[1].modifiedDate)
    }

    // MARK: - Vehicle Pairing QR & Mobile v2 API Tests

    func testVehiclePairingQRValidAndInvalid() {
        let validTicket = String(repeating: "AbCdEf0123_-", count: 4) // 48 chars
        let parsed = VehiclePairingTicket.parse(qrString: "lightbox://pair?v=2&ticket=\(validTicket)")
        XCTAssertEqual(parsed, VehiclePairingTicket(ticket: validTicket, version: 2))

        XCTAssertNil(VehiclePairingTicket.parse(qrString: "lightbox://pair?v=1&ticket=\(validTicket)"))
        XCTAssertNil(VehiclePairingTicket.parse(qrString: "lightbox://pair?v=2&ticket=short"))
        XCTAssertNil(VehiclePairingTicket.parse(qrString: "https://example.com/pair?v=2&ticket=\(validTicket)"))
    }

    func testMobileAPIEnvelopeUnwrapAndErrors() throws {
        let okBody = """
        {"code":0,"data":{"binding_id":"bnd_123","vehicle_name":"领克900"}}
        """.data(using: .utf8)!
        let unwrapped = try MobileAPIEnvelope.unwrapData(from: okBody, httpStatus: 200)
        let dict = try XCTUnwrap(unwrapped as? [String: Any])
        let vehicle = BoundVehicle.parse(from: dict)
        XCTAssertEqual(vehicle?.bindingId, "bnd_123")
        XCTAssertEqual(vehicle?.vehicleName, "领克900")

        let errBody = """
        {"code":"EXPIRED","msg":"ticket expired"}
        """.data(using: .utf8)!
        XCTAssertThrowsError(try MobileAPIEnvelope.unwrapData(from: errBody, httpStatus: 410)) { error in
            guard let apiError = error as? MobileAPIError else {
                return XCTFail("Expected MobileAPIError")
            }
            XCTAssertEqual(apiError.httpStatus, 410)
            XCTAssertTrue(apiError.localizedDescription.contains("过期"))
        }
    }

    func testRTCSessionTicketParsing() throws {
        let dataObj: [String: Any] = [
            "ws_path": "/rtc-v2",
            "ws_token": "tok_xyz_123",
            "expires_at": 1796400000,
            "purpose": "view",
            "remote_plan": "smooth",
            "quality": 1,
            "daily_limit_sec": 1800,
            "daily_used_sec": 300,
            "daily_remaining_sec": 1500,
            "session_limit_sec": 300
        ]
        let ticket = try RTCSessionTicket.parse(from: dataObj, bindingId: "b/1", requestedPurpose: "view", requestedQuality: 1)
        XCTAssertEqual(ticket.wsURL.absoluteString, "wss://api.xuewan.uk/rtc-v2")
        XCTAssertEqual(ticket.wsToken, "tok_xyz_123")
        XCTAssertEqual(ticket.dailyRemainingSec, 1500)
        XCTAssertTrue(ticket.telemetryURL.absoluteString.contains("b%2F1"))
    }

    // MARK: - Control & Light Show Protocol Tests

    func testCapabilitiesAndLightLibraryParsing() {
        let caps = ControlCapabilities.parse(from: [
            "lights": ["status", "stop_all", "not_whitelisted"],
            "lights.library": ["catalog", "play", "stop"],
            "vehicle_info": ["status"]
        ])
        XCTAssertTrue(caps.supports(capability: "lights", action: "status"))
        XCTAssertTrue(caps.supports(capability: "lights.library", action: "play"))
        XCTAssertFalse(caps.supports(capability: "lights", action: "not_whitelisted"))

        let libRaw: [String: Any] = [
            "revision": "rev-42",
            "items": [
                ["id": "builtin:welcome", "key": "welcome", "label": "星河迎宾", "type": "dynamic", "source": "builtin", "factory": true],
                ["id": "market:cyber01", "key": "cyber01", "label": "赛博霓虹", "type": "static", "source": "market", "factory": false],
                ["id": "x", "key": "bad", "label": "TooShortId", "type": "static", "source": "builtin"]
            ]
        ]
        let parsed = LightLibraryItem.parseLibrary(from: libRaw)
        XCTAssertEqual(parsed.revision, "rev-42")
        XCTAssertEqual(parsed.items.count, 2)
        XCTAssertEqual(parsed.items[0].sourceLabel, "原厂")
        XCTAssertEqual(parsed.items[1].sourceLabel, "灯语市场")
        XCTAssertEqual(parsed.items[1].typeLabel, "静态")
    }

    func testRelayUnwrapAndCameraListParsing() {
        let relayText = """
        {"t":"relay","message":{"t":"camlist","cams":[{"id":"10","name":"摄像头1","avail":true},{"id":"oms_inner_front","name":"","avail":false}]}}
        """
        let unwrapped = ControlProtocolCodec.unwrapRelayJSON(relayText)
        XCTAssertEqual(unwrapped?["t"] as? String, "camlist")
        let cams = RemoteCameraInfo.parseCamList(from: unwrapped ?? [:])
        XCTAssertEqual(cams.count, 2)
        XCTAssertEqual(cams[0].name, "前视")
        XCTAssertEqual(cams[1].name, "车内2")
        XCTAssertFalse(cams[1].isAvailable)
    }

    // MARK: - Car ADB App & Permission Parser Tests

    func testCarAppParsers() {
        let installed = """
        package:uk.xuewan.lightbox
        package:com.autonavi.amapauto
        """
        let all = """
        package:uk.xuewan.lightbox
        package:uk.xuewan.lightbox.rear
        package:com.autonavi.amapauto
        """
        let merged = CarAppParser.mergeThirdPartyPackages(installedOutput: installed, includingUninstalledOutput: all)
        XCTAssertEqual(merged.count, 3)
        XCTAssertEqual(merged[0].packageName, "uk.xuewan.lightbox")
        XCTAssertTrue(merged[0].isInstalled)
        XCTAssertEqual(merged[1].packageName, "uk.xuewan.lightbox.rear")
        XCTAssertFalse(merged[1].isInstalled)

        let version = CarAppParser.parseDumpsysVersion("  versionCode=118 minSdk=29 targetSdk=34\n  versionName=3.7.0\n")
        XCTAssertEqual(version.versionCode, 118)
        XCTAssertEqual(version.versionName, "3.7.0")

        XCTAssertTrue(CarAppParser.parseAppOpsAllowed("Uid mode: SYSTEM_ALERT_WINDOW: allow"))
        XCTAssertFalse(CarAppParser.parseAppOpsAllowed("Uid mode: SYSTEM_ALERT_WINDOW: ignore"))

        let existing = CarAppParser.parseEnabledAccessibilityServices("com.flyme.a/svc1:com.flyme.b/svc2")
        XCTAssertEqual(existing, ["com.flyme.a/svc1", "com.flyme.b/svc2"])
        let combined = CarAppParser.buildAdditiveAccessibilityServices(existing: existing, adding: CarMaintenanceStatus.hudServiceComponent)
        XCTAssertEqual(combined, "com.flyme.a/svc1:com.flyme.b/svc2:\(CarMaintenanceStatus.hudServiceComponent)")
    }
}

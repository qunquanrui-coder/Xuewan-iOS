import Foundation
import XCTest
@testable import LightboxProtocol

final class ADBProtocolTests: XCTestCase {
    func testMessageRoundTripAndChecksumModes() throws {
        let open = ADBMessage.open(localId: 7, destination: "shell:getprop ro.product.model")
        let encoded = open.encode(skipChecksum: false)
        let header = try ADBMessage.Header(data: encoded.prefix(ADBMessage.headerSize))
        let decoded = try ADBMessage.decode(
            header: header,
            payload: Data(encoded.dropFirst(ADBMessage.headerSize)),
            protocolVersion: ADBMessage.legacyVersion
        )
        XCTAssertEqual(decoded, open)

        let zeroChecksumEncoded = open.encode(skipChecksum: true)
        let zeroHeader = try ADBMessage.Header(data: zeroChecksumEncoded.prefix(ADBMessage.headerSize))
        XCTAssertThrowsError(try ADBMessage.decode(
            header: zeroHeader,
            payload: Data(zeroChecksumEncoded.dropFirst(ADBMessage.headerSize)),
            protocolVersion: ADBMessage.legacyVersion
        ))
        let decodedV1 = try ADBMessage.decode(
            header: zeroHeader,
            payload: Data(zeroChecksumEncoded.dropFirst(ADBMessage.headerSize)),
            protocolVersion: ADBMessage.skipChecksumVersion
        )
        XCTAssertEqual(decodedV1, open)

        // Android adbd with skip-checksum (0x01000001) sends AUTH TOKEN with checksum=0 before CNXN completes.
        let authToken = ADBMessage(command: .auth, arg0: ADBAuthType.token.rawValue, arg1: 0, payload: Data(repeating: 0x5a, count: 20))
        let zeroAuth = authToken.encode(skipChecksum: true)
        let authHeader = try ADBMessage.Header(data: zeroAuth.prefix(ADBMessage.headerSize))
        let decodedAuth = try ADBMessage.decode(
            header: authHeader,
            payload: Data(zeroAuth.dropFirst(ADBMessage.headerSize)),
            protocolVersion: ADBMessage.legacyVersion
        )
        XCTAssertEqual(decodedAuth, authToken)
    }

    func testDeviceBannerParsing() {
        let banner = ADBDeviceBanner(payload: Data("device::ro.product.name=lynkco900;ro.product.model=900-IVI;ro.product.device=meizu_car;features=shell_v2,cmd,stat_v2\0".utf8))
        XCTAssertEqual(banner.state, "device")
        XCTAssertEqual(banner.model, "900-IVI")
        XCTAssertEqual(banner.product, "lynkco900")
        XCTAssertEqual(banner.device, "meizu_car")
        XCTAssertEqual(banner.features, ["shell_v2", "cmd", "stat_v2"])
        XCTAssertEqual(banner.displayName, "900-IVI / lynkco900 / meizu_car")
    }

    func testRSAPublicKeyAOSPMontgomeryEncodingMatchesReference() throws {
        var modBytes = [UInt8](repeating: 0, count: 256)
        modBytes[0] = 0xC3
        for i in 1..<255 {
            modBytes[i] = UInt8((i * 37 + 11) & 0xFF)
        }
        modBytes[255] = 0x9D

        // Build PKCS#1 DER: SEQUENCE { INTEGER modulus, INTEGER 65537 }
        var der = Data([0x30, 0x82, 0x01, 0x0A])
        der.append(contentsOf: [0x02, 0x82, 0x01, 0x01, 0x00]) // leading 0x00 because MSB >= 0x80
        der.append(contentsOf: modBytes)
        der.append(contentsOf: [0x02, 0x03, 0x01, 0x00, 0x01]) // e = 65537

        let parsed = try ADBRSAPublicKey.parsePKCS1DER(der)
        XCTAssertEqual(parsed.modulus, Data(modBytes))
        XCTAssertEqual(parsed.exponent, 65537)

        let rawStruct = try ADBRSAPublicKey.encodeStruct(modulusBigEndian: parsed.modulus, exponent: parsed.exponent)
        XCTAssertEqual(rawStruct.count, ADBRSAPublicKey.encodedStructSize)

        func readLE32(_ offset: Int) -> UInt32 {
            let b = Array(rawStruct[offset..<(offset + 4)])
            return UInt32(b[0]) | (UInt32(b[1]) << 8) | (UInt32(b[2]) << 16) | (UInt32(b[3]) << 24)
        }

        XCTAssertEqual(readLE32(0), 64)
        XCTAssertEqual(readLE32(4), 0xa935334b)
        // First 4 and last 4 words of R^2 mod N verified against Python big-int arithmetic.
        let rrOffset = 8 + 256
        XCTAssertEqual(readLE32(rrOffset + 0), 0xf3d2a53c)
        XCTAssertEqual(readLE32(rrOffset + 4), 0xc8517ed6)
        XCTAssertEqual(readLE32(rrOffset + 8), 0x349ec65b)
        XCTAssertEqual(readLE32(rrOffset + 12), 0x44176101)
        XCTAssertEqual(readLE32(rrOffset + 60 * 4), 0xcafdf743)
        XCTAssertEqual(readLE32(rrOffset + 61 * 4), 0x4a687fb7)
        XCTAssertEqual(readLE32(rrOffset + 62 * 4), 0x4a3401be)
        XCTAssertEqual(readLE32(rrOffset + 63 * 4), 0xb1c3cd07)
        XCTAssertEqual(readLE32(520), 65537)

        let payload = try ADBRSAPublicKey.formatPayload(pkcs1PublicKeyDER: der, comment: "test@ios")
        XCTAssertEqual(payload.last, 0)
        let payloadText = String(decoding: payload.dropLast(), as: UTF8.self)
        XCTAssertTrue(payloadText.hasSuffix(" test@ios"))
    }

    func testSyncProtocolEncodingAndPathSanitization() {
        let send = ADBSyncProtocol.sendHeader(remotePath: "/data/local/tmp/test.apk")
        XCTAssertEqual(String(decoding: send.prefix(4), as: UTF8.self), "SEND")

        XCTAssertEqual(ADBSyncProtocol.parseStatus(Data("OKAY\0\0\0\0".utf8)), .okay)
        var fail = Data("FAIL".utf8)
        fail.append(contentsOf: [4, 0, 0, 0])
        fail.append(contentsOf: "nope".utf8)
        XCTAssertEqual(ADBSyncProtocol.parseStatus(fail), .fail("nope"))
        XCTAssertEqual(ADBSyncProtocol.parseStatus(Data("OK".utf8)), .incomplete)

        XCTAssertEqual(
            ADBSyncProtocol.safeRemoteAPKPath(fileName: "lightbox max; rm -rf .apk"),
            "/data/local/tmp/xuewan_lightbox_max__rm_-rf_.apk"
        )
        XCTAssertEqual(
            ADBSyncProtocol.safeRemoteAPKPath(fileName: "../../etc/evil.apk"),
            "/data/local/tmp/xuewan_evil.apk"
        )
    }

    func testQRPayloadParser() {
        XCTAssertEqual(
            QRPayload.parse("WIFI:T:ADB;S:adb-1234;P:998877;;"),
            .adbPairing(serviceName: "adb-1234", password: "998877")
        )
        XCTAssertEqual(
            QRPayload.parse("WIFI:T:WPA;S:LynkCo900-AP;P:12345678;;"),
            .wifiHotspot(ssid: "LynkCo900-AP", password: "12345678", security: "WPA")
        )
        XCTAssertEqual(
            QRPayload.parse("https://app.xuewan.uk/app/24"),
            .url(URL(string: "https://app.xuewan.uk/app/24")!)
        )
        if case .json(let pairs, _) = QRPayload.parse("{\"car\":\"900\",\"ver\":1}") {
            XCTAssertEqual(pairs.count, 2)
            XCTAssertEqual(pairs[0].key, "car")
        } else {
            XCTFail("Expected JSON payload")
        }
    }

    func testOTAPackageMetadataParsingAndValidation() throws {
        let json = """
        {
          "packageName": "uk.xuewan.lightbox",
          "versionName": "3.7.0",
          "versionCode": 118,
          "payloadUrl": "https://linkco900-1308841877.cos.ap-guangzhou.myqcloud.com/lbdl/lightbox_max_direct.bin?q-signature=abc",
          "size": 128338765,
          "sha256": "F5BB1AB836B28BFE83AC6D355EF92C3089F8510E184ACB9D20F64C6AF1B44DB9",
          "expiresIn": 3600
        }
        """
        let meta = try OTAPackageMetadata.parse(data: Data(json.utf8), kind: .lightboxMax)
        XCTAssertEqual(meta.packageName, "uk.xuewan.lightbox")
        XCTAssertEqual(meta.versionName, "3.7.0")
        XCTAssertEqual(meta.versionCode, 118)
        XCTAssertEqual(meta.size, 128338765)
        XCTAssertEqual(meta.sha256, "f5bb1ab836b28bfe83ac6d355ef92c3089f8510e184acb9d20f64c6af1b44db9")

        // Reject wrong package name
        XCTAssertThrowsError(try OTAPackageMetadata.parse(data: Data(json.utf8), kind: .lightboxRear))
    }

    func testADBUserProfileParser() {
        let output = """
        Users:
            UserInfo{0:Driver:413} running
            UserInfo{12:CenterDisplay:13} running
            UserInfo{13:Passenger:13}
            UserInfo{100:RearEntertainment:13} running
        """
        let users = ADBUserProfileParser.parse(output)
        XCTAssertEqual(users.map(\.id), [0, 12, 13, 100])
        XCTAssertTrue(users[1].isRunning)
        XCTAssertFalse(users[2].isRunning)
        XCTAssertTrue(users[1].displayLabel.contains("中控屏"))
        XCTAssertTrue(users[3].displayLabel.contains("后排娱乐屏"))
    }
}

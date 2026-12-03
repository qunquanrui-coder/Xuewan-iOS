import Foundation
import XCTest
@testable import LightboxProtocol

final class ADBHandshakeTests: XCTestCase {
    func testRequestMatchesTheExistingLabProbe() {
        let expected: [UInt8] = [
            0x43, 0x4e, 0x58, 0x4e, 0, 0, 0, 1, 0, 16, 0, 0,
            7, 0, 0, 0, 0x32, 2, 0, 0, 0xbc, 0xb1, 0xa7, 0xb1,
            0x68, 0x6f, 0x73, 0x74, 0x3a, 0x3a, 0,
        ]
        XCTAssertEqual(Array(ADBHandshake.request), expected)
    }

    func testRequestsForAuthorizationAndTLS() throws {
        let token = Data(repeating: 0, count: 20)
        let auth = try ADBHandshake.Header(header(command: 0x48545541, argument: 1, payload: token))
        XCTAssertEqual(try ADBHandshake.classify(auth, payload: token), .authorizationRequired)
        let tls = try ADBHandshake.Header(header(command: 0x534c5453, argument: 0x01000000, payload: Data()))
        XCTAssertEqual(try ADBHandshake.classify(tls, payload: Data()), .tlsRequired)
    }

    func testConnectedResponse() throws {
        let data = Data("device::\0".utf8)
        let reply = try ADBHandshake.Header(header(command: 0x4e584e43, argument: 0x01000001, max: 4096, payload: data))
        XCTAssertEqual(try ADBHandshake.classify(reply, payload: data), .connected(version: 0x01000001))
    }

    func testRejectsMalformedFrames() throws {
        let token = Data(repeating: 0, count: 20)
        let oversized = header(command: 0x48545541, argument: 1, payload: Data(repeating: 0, count: 4097))
        XCTAssertThrowsError(try ADBHandshake.Header(oversized))
        XCTAssertThrowsError(try ADBHandshake.Header(Data(repeating: 0, count: 23)))
        var corrupted = header(command: 0x48545541, argument: 1, payload: token)
        corrupted[23] = 0
        XCTAssertThrowsError(try ADBHandshake.Header(corrupted))
        let frame = try ADBHandshake.Header(header(command: 0x48545541, argument: 1, payload: token))
        XCTAssertThrowsError(try ADBHandshake.classify(frame, payload: Data(repeating: 1, count: 20)))
        XCTAssertThrowsError(try ADBHandshake.classify(frame, payload: Data()))
    }

    func testOnlyExplicitLocalAddressesAreAccepted() {
        XCTAssertEqual(LocalEndpoint(address: "127.0.0.1", port: "5569")?.port, 5569)
        XCTAssertEqual(LocalEndpoint(address: "192.168.1.8", port: "1234")?.host, "192.168.1.8")
        XCTAssertNotNil(LocalEndpoint(address: "172.31.1.8", port: "1234"))
        XCTAssertNil(LocalEndpoint(address: "172.32.1.8", port: "1234"))
        XCTAssertNil(LocalEndpoint(address: "8.8.8.8", port: "1234"))
        XCTAssertNil(LocalEndpoint(address: "192..168.1.8", port: "1234"))
        XCTAssertNil(LocalEndpoint(address: "127.0.0.1", port: "0"))
        XCTAssertNil(LocalEndpoint(address: "127.0.0.1", port: "+1"))
        XCTAssertNil(LocalEndpoint(address: "127.0.0.1", port: "65536"))
    }

    private func header(command: UInt32, argument: UInt32, max: UInt32 = 0, payload: Data) -> Data {
        let checksum = payload.reduce(UInt32(0)) { $0 + UInt32($1) }
        return Data([command, argument, max, UInt32(payload.count), checksum, ~command].flatMap { value in
            [0, 8, 16, 24].map { UInt8(truncatingIfNeeded: value >> $0) }
        })
    }
}

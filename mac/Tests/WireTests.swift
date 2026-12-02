import CryptoKit
import XCTest
@testable import cabledrop

final class WireTests: XCTestCase {
    func testFramePrefixIsBigEndianBodyLength() throws {
        let packet = try Wire.frame(Hello())
        XCTAssertEqual(try Wire.length(Data(packet.prefix(4))), packet.count - 4)
        let hello = try JSONDecoder().decode(Hello.self, from: packet.dropFirst(4))
        XCTAssertNoThrow(try hello.validate())
    }

    func testRejectsBadFrameLengths() {
        for prefix: [UInt8] in [[], [0, 2], [0, 0, 0, 0], [0, 1, 0, 1]] {
            XCTAssertThrowsError(try Wire.length(Data(prefix)))
        }
        XCTAssertThrowsError(try Wire.frame(String(repeating: "x", count: Wire.maxHeader)))
    }

    func testHandshakeUsesFixedNameAndExactVersion() throws {
        let hello = Hello()
        XCTAssertEqual(hello.service, "CableDrop")
        XCTAssertThrowsError(try Hello(command: "send").validate())
        XCTAssertThrowsError(try Hello(service: "com.example.cabledrop.ios").validate())
        XCTAssertThrowsError(try PhoneStatus(version: Wire.version + 1, name: "iPhone", expiry: nil).validate())
        XCTAssertNoThrow(try PhoneStatus(name: "iPhone", expiry: nil).validate())
    }
}

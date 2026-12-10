import XCTest
@testable import VeltrixMobileCore

final class GatewayClientTests: XCTestCase {
    func testParseOnlineTrue() throws {
        let data = Data(#"{"host":{"online":true}}"#.utf8)
        XCTAssertEqual(VeltrixGatewayClient.parseOnline(from: data), true)
    }

    func testParseOnlineMissingIsNil() throws {
        let data = Data(#"{"ok":true}"#.utf8)
        XCTAssertNil(VeltrixGatewayClient.parseOnline(from: data))
    }
}

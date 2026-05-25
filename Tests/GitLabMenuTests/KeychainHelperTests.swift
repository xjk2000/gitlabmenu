import XCTest
@testable import GitLabMenu

final class KeychainHelperTests: XCTestCase {

    // 隔离测试用 service 名,避免污染主 service
    private let service = "GitLabMenuTests-\(UUID().uuidString)"

    override func tearDown() {
        // 清理本测试用 service 下所有项
        try? KeychainHelper(service: service).removeAll()
    }

    func testSetThenGet() throws {
        let kc = KeychainHelper(service: service)
        try kc.set("super-secret", for: "user-a")
        XCTAssertEqual(try kc.get("user-a"), "super-secret")
    }

    func testGetMissingReturnsNil() throws {
        let kc = KeychainHelper(service: service)
        XCTAssertNil(try kc.get("nonexistent"))
    }

    func testOverwriteValue() throws {
        let kc = KeychainHelper(service: service)
        try kc.set("v1", for: "user-a")
        try kc.set("v2", for: "user-a")
        XCTAssertEqual(try kc.get("user-a"), "v2")
    }

    func testRemove() throws {
        let kc = KeychainHelper(service: service)
        try kc.set("x", for: "user-a")
        try kc.remove("user-a")
        XCTAssertNil(try kc.get("user-a"))
    }
}

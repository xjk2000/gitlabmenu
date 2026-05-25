import XCTest
@testable import GitLabMenu

final class LinkHeaderTests: XCTestCase {
    func testParseNextRel() {
        let h = #"<https://x/api/v4/projects?page=2&per_page=100>; rel="next", <https://x/api/v4/projects?page=1&per_page=100>; rel="first", <https://x/api/v4/projects?page=3&per_page=100>; rel="last""#
        XCTAssertEqual(
            LinkHeader.nextURL(from: h)?.absoluteString,
            "https://x/api/v4/projects?page=2&per_page=100"
        )
    }

    func testNoNextReturnsNil() {
        let h = #"<https://x/api/v4/projects?page=3>; rel="last""#
        XCTAssertNil(LinkHeader.nextURL(from: h))
    }

    func testEmptyHeader() {
        XCTAssertNil(LinkHeader.nextURL(from: ""))
        XCTAssertNil(LinkHeader.nextURL(from: nil))
    }

    func testParseNextURLWithCommaInQuery() {
        let h = #"<https://x/api/v4/projects?labels=bug,feature&page=2>; rel="next""#
        XCTAssertEqual(
            LinkHeader.nextURL(from: h)?.absoluteString,
            "https://x/api/v4/projects?labels=bug,feature&page=2"
        )
    }
}

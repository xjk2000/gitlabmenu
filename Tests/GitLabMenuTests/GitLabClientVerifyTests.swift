import XCTest
@testable import GitLabMenu

final class GitLabClientVerifyTests: XCTestCase {

    private func makeClient(handler: @escaping MockURLProtocol.Handler) -> GitLabClient {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockURLProtocol.self]
        MockURLProtocol.handler = handler
        let session = URLSession(configuration: cfg)
        let inst = GitLabInstance(
            id: UUID(),
            name: "t",
            baseURL: URL(string: "https://g.test")!,
            defaultCloneRoot: URL(fileURLWithPath: "/tmp"),
            cloneProtocol: .https
        )
        return GitLabClient(instance: inst, token: "tk", session: session)
    }

    func testVerifyOk() async throws {
        let client = makeClient { req in
            XCTAssertEqual(req.value(forHTTPHeaderField: "PRIVATE-TOKEN"), "tk")
            XCTAssertEqual(req.url?.absoluteString, "https://g.test/api/v4/user")
            let body = #"{"id":1,"username":"u","name":"User"}"#.data(using: .utf8)!
            return (HTTPURLResponse(url: req.url!, statusCode: 200,
                                     httpVersion: nil, headerFields: nil)!, body)
        }
        let user = try await client.verifyToken()
        XCTAssertEqual(user.username, "u")
    }

    func testVerify401() async {
        let client = makeClient { req in
            (HTTPURLResponse(url: req.url!, statusCode: 401,
                              httpVersion: nil, headerFields: nil)!,
             Data())
        }
        do {
            _ = try await client.verifyToken()
            XCTFail("expected unauthorized")
        } catch GitLabError.unauthorized {
            // 期望
        } catch {
            XCTFail("wrong error: \(error)")
        }
    }
}

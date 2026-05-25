import XCTest
@testable import GitLabMenu

final class GitLabClientProjectsTests: XCTestCase {

    private func makeClient(handler: @escaping MockURLProtocol.Handler) -> GitLabClient {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockURLProtocol.self]
        MockURLProtocol.handler = handler
        let session = URLSession(configuration: cfg)
        let inst = GitLabInstance(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: "t",
            baseURL: URL(string: "https://g.test")!,
            defaultCloneRoot: URL(fileURLWithPath: "/tmp"),
            cloneProtocol: .https
        )
        return GitLabClient(instance: inst, token: "tk", session: session,
                            retryPolicy: RetryPolicy(maxAttempts: 3, baseDelayMs: 1))
    }

    private func projectsPage(start: Int, count: Int) -> Data {
        let items = (0..<count).map { offset -> String in
            let id = start + offset
            return """
            {"id":\(id),"name":"p\(id)","path_with_namespace":"g/p\(id)",
             "http_url_to_repo":"https://g.test/g/p\(id).git",
             "ssh_url_to_repo":"git@g.test:g/p\(id).git",
             "default_branch":"main","last_activity_at":null,
             "web_url":"https://g.test/g/p\(id)"}
            """
        }
        return "[\(items.joined(separator: ","))]".data(using: .utf8)!
    }

    func testListMyProjectsTwoPages() async throws {
        var call = 0
        let client = makeClient { req in
            call += 1
            if call == 1 {
                XCTAssertTrue(req.url!.absoluteString.contains("membership=true"))
                let headers = [
                    "Link": #"<https://g.test/api/v4/projects?page=2&per_page=100&membership=true>; rel="next""#
                ]
                return (HTTPURLResponse(url: req.url!, statusCode: 200,
                                         httpVersion: nil, headerFields: headers)!,
                        self.projectsPage(start: 1, count: 100))
            } else {
                XCTAssertTrue(req.url!.absoluteString.contains("page=2"))
                return (HTTPURLResponse(url: req.url!, statusCode: 200,
                                         httpVersion: nil, headerFields: nil)!,
                        self.projectsPage(start: 101, count: 50))
            }
        }
        let projects = try await client.listMyProjects()
        XCTAssertEqual(projects.count, 150)
        XCTAssertEqual(projects.first?.id, 1)
        XCTAssertEqual(projects.last?.id, 150)
        XCTAssertEqual(call, 2)
    }

    func testListMyProjectsParsesFractionalSecondLastActivityAt() async throws {
        let client = makeClient { req in
            let body = """
            [{"id":1,"name":"p1","path_with_namespace":"g/p1",
              "http_url_to_repo":"https://g.test/g/p1.git",
              "ssh_url_to_repo":"git@g.test:g/p1.git",
              "default_branch":"main",
              "last_activity_at":"2026-05-25T07:12:34.567Z",
              "web_url":"https://g.test/g/p1"}]
            """.data(using: .utf8)!
            return (HTTPURLResponse(url: req.url!, statusCode: 200,
                                     httpVersion: nil, headerFields: nil)!,
                    body)
        }

        let projects = try await client.listMyProjects()

        XCTAssertEqual(projects.count, 1)
        XCTAssertNotNil(projects[0].lastActivityAt)
    }

    func testRetryOn5xx() async throws {
        var call = 0
        let client = makeClient { req in
            call += 1
            if call < 3 {
                return (HTTPURLResponse(url: req.url!, statusCode: 503,
                                         httpVersion: nil, headerFields: nil)!,
                        Data())
            }
            return (HTTPURLResponse(url: req.url!, statusCode: 200,
                                     httpVersion: nil, headerFields: nil)!,
                    self.projectsPage(start: 1, count: 1))
        }
        let projects = try await client.listMyProjects()
        XCTAssertEqual(projects.count, 1)
        XCTAssertEqual(call, 3)
    }

    func testRetryGiveUpAfterMax() async {
        let client = makeClient { req in
            (HTTPURLResponse(url: req.url!, statusCode: 503,
                              httpVersion: nil, headerFields: nil)!,
             Data())
        }
        do {
            _ = try await client.listMyProjects()
            XCTFail("expected failure")
        } catch GitLabError.httpStatus(let code, _) {
            XCTAssertEqual(code, 503)
        } catch { XCTFail("wrong error: \(error)") }
    }

    func testRetryGiveUp429PreservesRateLimited() async {
        let client = makeClient { req in
            (HTTPURLResponse(url: req.url!, statusCode: 429,
                              httpVersion: nil,
                              headerFields: ["Retry-After": "0"])!,
             Data())
        }
        do {
            _ = try await client.listMyProjects()
            XCTFail("expected failure")
        } catch GitLabError.rateLimited {
            // 期望保留 rateLimited 错误
        } catch { XCTFail("wrong error: \(error)") }
    }
}

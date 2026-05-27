import XCTest
@testable import GitLabMenu

final class GitLabClientPipelineTests: XCTestCase {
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
                            retryPolicy: RetryPolicy(maxAttempts: 1, baseDelayMs: 1))
    }

    func testFetchLatestPipelineBuildsProjectPipelineRequestAndParsesStatus() async throws {
        let client = makeClient { req in
            XCTAssertEqual(req.value(forHTTPHeaderField: "PRIVATE-TOKEN"), "tk")
            XCTAssertEqual(req.url?.path, "/api/v4/projects/42/pipelines")
            let items = URLComponents(url: req.url!, resolvingAgainstBaseURL: false)?.queryItems
            XCTAssertEqual(items?.first(where: { $0.name == "ref" })?.value, "release/2026.05")
            XCTAssertEqual(items?.first(where: { $0.name == "per_page" })?.value, "1")
            XCTAssertEqual(items?.first(where: { $0.name == "order_by" })?.value, "id")
            XCTAssertEqual(items?.first(where: { $0.name == "sort" })?.value, "desc")
            let body = """
            [{"id":9,"status":"running",
              "web_url":"https://g.test/group/app/-/pipelines/9",
              "created_at":"2026-05-25T07:00:00.000Z",
              "started_at":"2026-05-25T07:01:00.000Z",
              "updated_at":"2026-05-25T07:12:34.567Z"}]
            """.data(using: .utf8)!
            return (HTTPURLResponse(url: req.url!, statusCode: 200,
                                     httpVersion: nil, headerFields: nil)!,
                    body)
        }

        let result = try await client.latestPipeline(projectId: 42, branch: "release/2026.05")

        XCTAssertEqual(result.status, .running)
        XCTAssertEqual(result.webURL, URL(string: "https://g.test/group/app/-/pipelines/9")!)
        XCTAssertNotNil(result.updatedAt)
        XCTAssertEqual(result.startedAt, ISO8601DateFormatter().date(from: "2026-05-25T07:01:00Z"))
    }

    func testFetchLatestPipelineReturnsUnknownWhenBranchHasNoPipelines() async throws {
        let client = makeClient { req in
            (HTTPURLResponse(url: req.url!, statusCode: 200,
                              httpVersion: nil, headerFields: nil)!,
             "[]".data(using: .utf8)!)
        }

        let result = try await client.latestPipeline(projectId: 42, branch: "main")

        XCTAssertEqual(result.status, .unknown)
        XCTAssertNil(result.webURL)
    }

    func testCurrentOrLatestPipelinePrefersRunningMatchingDynamicReleasePipeline() async throws {
        let client = makeClient { req in
            XCTAssertEqual(req.url?.path, "/api/v4/projects/42/pipelines")
            let items = URLComponents(url: req.url!, resolvingAgainstBaseURL: false)?.queryItems
            XCTAssertNil(items?.first(where: { $0.name == "ref" })?.value)
            XCTAssertEqual(items?.first(where: { $0.name == "per_page" })?.value, "100")
            XCTAssertEqual(items?.first(where: { $0.name == "order_by" })?.value, "id")
            XCTAssertEqual(items?.first(where: { $0.name == "sort" })?.value, "desc")
            let body = """
            [
              {"id":11,"ref":"release-20260527-09","status":"manual",
               "web_url":"https://g.test/group/app/-/pipelines/11",
               "created_at":"2026-05-27T08:00:00.000Z",
               "updated_at":"2026-05-27T08:01:00.000Z"},
              {"id":10,"ref":"release-20260527-08","status":"running",
               "web_url":"https://g.test/group/app/-/pipelines/10",
               "created_at":"2026-05-27T07:00:00.000Z",
               "started_at":"2026-05-27T07:01:00.000Z",
               "updated_at":"2026-05-27T07:12:34.567Z"},
              {"id":9,"ref":"test20260527","status":"running",
               "web_url":"https://g.test/group/app/-/pipelines/9",
               "created_at":"2026-05-27T06:00:00.000Z",
               "updated_at":"2026-05-27T06:01:00.000Z"}
            ]
            """.data(using: .utf8)!
            return (HTTPURLResponse(url: req.url!, statusCode: 200,
                                     httpVersion: nil, headerFields: nil)!,
                    body)
        }

        let result = try await client.currentOrLatestPipeline(
            projectId: 42,
            selector: .rule(prefix: "release", separator: "-", format: .yyyymmddWithTail)
        )

        XCTAssertEqual(result.status, .running)
        XCTAssertEqual(result.ref, "release-20260527-08")
        XCTAssertEqual(result.webURL, URL(string: "https://g.test/group/app/-/pipelines/10")!)
    }

    func testListBranchesBuildsRepositoryBranchesRequest() async throws {
        let client = makeClient { req in
            XCTAssertEqual(req.url?.path, "/api/v4/projects/42/repository/branches")
            let items = URLComponents(url: req.url!, resolvingAgainstBaseURL: false)?.queryItems
            XCTAssertEqual(items?.first(where: { $0.name == "per_page" })?.value, "100")
            XCTAssertEqual(items?.first(where: { $0.name == "search" })?.value, "^test-")
            let body = """
            [{"name":"test-20260520"},{"name":"test-20260525"}]
            """.data(using: .utf8)!
            return (HTTPURLResponse(url: req.url!, statusCode: 200,
                                     httpVersion: nil, headerFields: nil)!,
                    body)
        }

        let branches = try await client.listBranches(projectId: 42, search: "^test-")

        XCTAssertEqual(branches, [
            GLBranch(name: "test-20260520"),
            GLBranch(name: "test-20260525")
        ])
    }

    func testRecentSuccessDurationsFetchesSuccessfulPipelinesAndPipelineDetails() async throws {
        let client = makeClient { req in
            switch req.url?.path {
            case "/api/v4/projects/42/pipelines":
                let items = URLComponents(url: req.url!, resolvingAgainstBaseURL: false)?.queryItems
                XCTAssertEqual(items?.first(where: { $0.name == "ref" })?.value, "main")
                XCTAssertEqual(items?.first(where: { $0.name == "status" })?.value, "success")
                XCTAssertEqual(items?.first(where: { $0.name == "per_page" })?.value, "2")
                let body = """
                [{"id":7,"status":"success"},{"id":8,"status":"success"}]
                """.data(using: .utf8)!
                return (HTTPURLResponse(url: req.url!, statusCode: 200,
                                         httpVersion: nil, headerFields: nil)!,
                        body)
            case "/api/v4/projects/42/pipelines/7":
                let body = """
                {"id":7,"status":"success","duration":30}
                """.data(using: .utf8)!
                return (HTTPURLResponse(url: req.url!, statusCode: 200,
                                         httpVersion: nil, headerFields: nil)!,
                        body)
            case "/api/v4/projects/42/pipelines/8":
                let body = """
                {"id":8,"status":"success",
                 "started_at":"2026-05-25T07:00:00Z",
                 "finished_at":"2026-05-25T07:01:10Z"}
                """.data(using: .utf8)!
                return (HTTPURLResponse(url: req.url!, statusCode: 200,
                                         httpVersion: nil, headerFields: nil)!,
                        body)
            default:
                XCTFail("unexpected request: \(req.url?.absoluteString ?? "<nil>")")
                return (HTTPURLResponse(url: req.url!, statusCode: 404,
                                         httpVersion: nil, headerFields: nil)!,
                        Data())
            }
        }

        let durations = try await client.recentSuccessDurations(projectId: 42, branch: "main", limit: 2)

        XCTAssertEqual(durations.sorted(), [30, 70])
    }
}

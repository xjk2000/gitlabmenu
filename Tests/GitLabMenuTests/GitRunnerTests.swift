import XCTest
@testable import GitLabMenu

final class GitRunnerTests: XCTestCase {

    func testGitVersionRealRunner() async throws {
        let runner = GitRunner()
        let result = try await runner.run(["--version"], cwd: nil)
        XCTAssertTrue(result.succeeded)
        XCTAssertTrue(result.stdout.contains("git version"),
                      "got: \(result.stdout)")
    }

    func testFailingCommandReportsStderr() async throws {
        let runner = GitRunner()
        let result = try await runner.run(["this-cmd-does-not-exist"], cwd: nil)
        XCTAssertFalse(result.succeeded)
        XCTAssertFalse(result.stderr.isEmpty)
    }
}

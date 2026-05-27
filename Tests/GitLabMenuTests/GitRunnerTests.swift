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

    func testStreamsOutputWhileCommandIsRunning() async throws {
        let runner = GitRunner(gitPath: "/bin/sh")
        let collector = TestLogCollector()

        let result = try await runner.run(
            ["-c", "echo first; echo second >&2"],
            cwd: nil,
            output: { collector.append($0) }
        )

        XCTAssertTrue(result.succeeded)
        let messages = collector.snapshot().map(\.message)
        XCTAssertTrue(messages.contains("first"), "got \(messages)")
        XCTAssertTrue(messages.contains("second"), "got \(messages)")
    }

    func testCancellingRunTerminatesProcess() async throws {
        let runner = GitRunner(gitPath: "/bin/sh")
        let task = Task {
            try await runner.run(
                ["-c", "trap 'exit 143' TERM; while true; do sleep 1; done"],
                cwd: nil
            )
        }

        try await Task.sleep(nanoseconds: 200_000_000)
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch is CancellationError {
        } catch {
            XCTFail("expected CancellationError, got \(error)")
        }
    }
}

private final class TestLogCollector: @unchecked Sendable {
    private var entries: [GitOutput] = []
    private let lock = NSLock()

    func append(_ entry: GitOutput) {
        lock.lock()
        entries.append(entry)
        lock.unlock()
    }

    func snapshot() -> [GitOutput] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }
}

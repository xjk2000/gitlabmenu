import XCTest
@testable import GitLabMenu

final class TestProgressCollector: @unchecked Sendable {
    private var states: [Int: CloneItemState] = [:]
    private let lock = NSLock()
    func record(_ id: Int, _ s: CloneItemState) {
        lock.lock(); defer { lock.unlock() }
        states[id] = s
    }
    func snapshot() -> [Int: CloneItemState] {
        lock.lock(); defer { lock.unlock() }
        return states
    }
}

actor FakeGitRunner: GitRunning {
    var calls: [[String]] = []
    var stubs: [GitResult] = []
    func enqueue(_ result: GitResult) { stubs.append(result) }

    func run(_ args: [String], cwd: URL?) async throws -> GitResult {
        calls.append(args)
        guard !stubs.isEmpty else { return GitResult(exitCode: 0, stdout: "", stderr: "") }
        return stubs.removeFirst()
    }
}

final class CloneEngineTests: XCTestCase {

    private func makeProject(_ id: Int, _ ns: String) -> GLProject {
        GLProject(
            id: id, instanceId: UUID(),
            pathWithNamespace: ns, name: ns.split(separator: "/").last.map(String.init) ?? ns,
            httpUrlToRepo: URL(string: "https://g.test/\(ns).git")!,
            sshUrlToRepo: URL(string: "git@g.test:\(ns).git")!,
            defaultBranch: "main", lastActivityAt: nil,
            webURL: URL(string: "https://g.test/\(ns)")!
        )
    }

    private func makeJob(mode: CloneMode, root: URL,
                         projects: [GLProject]) -> CloneJob {
        let inst = GitLabInstance(
            id: UUID(), name: "t",
            baseURL: URL(string: "https://g.test")!,
            defaultCloneRoot: root,
            cloneProtocol: .https
        )
        return CloneJob(projects: projects, mode: mode,
                        rootDirectory: root, instance: inst)
    }

    func testSkipModeSkipsExistingRepo() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("clone-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        // 预置已存在的 .git
        let existing = root.appendingPathComponent("frontend/web-app/.git")
        try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: true)

        let runner = FakeGitRunner()
        let engine = CloneEngine(runner: runner, maxConcurrent: 2, token: "tk",
                                  stripTokenAfterClone: true)
        let job = makeJob(mode: .skip, root: root,
                          projects: [makeProject(1, "frontend/web-app")])

        let collector = TestProgressCollector()
        try await engine.execute(job: job) { id, s in collector.record(id, s) }
        let states = collector.snapshot()

        XCTAssertEqual(states[1], .skipped)
        let called = await runner.calls
        XCTAssertTrue(called.isEmpty, "skip mode should not invoke git, got \(called)")
    }

    func testPullModeOnExistingRunsFetchAndPull() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("clone-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let existing = root.appendingPathComponent("backend/api/.git")
        try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: true)

        let runner = FakeGitRunner()
        await runner.enqueue(GitResult(exitCode: 0, stdout: "", stderr: ""))  // fetch
        await runner.enqueue(GitResult(exitCode: 0, stdout: "", stderr: ""))  // pull
        let engine = CloneEngine(runner: runner, maxConcurrent: 2, token: "tk",
                                  stripTokenAfterClone: true)
        let job = makeJob(mode: .pull, root: root,
                          projects: [makeProject(2, "backend/api")])

        let collector = TestProgressCollector()
        try await engine.execute(job: job) { id, s in collector.record(id, s) }
        let states = collector.snapshot()

        XCTAssertEqual(states[2], .succeeded)
        let called = await runner.calls
        XCTAssertEqual(called.count, 2)
        XCTAssertEqual(called[0].first, "fetch")
        XCTAssertEqual(called[1].first, "pull")
    }

    func testPullModeOnMissingRepoRunsClone() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("clone-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        let runner = FakeGitRunner()
        await runner.enqueue(GitResult(exitCode: 0, stdout: "", stderr: ""))  // clone
        let engine = CloneEngine(runner: runner, maxConcurrent: 2, token: "tk",
                                  stripTokenAfterClone: false)
        let job = makeJob(mode: .pull, root: root,
                          projects: [makeProject(3, "infra/deploy")])

        let collector = TestProgressCollector()
        try await engine.execute(job: job) { id, s in collector.record(id, s) }
        let states = collector.snapshot()

        XCTAssertEqual(states[3], .succeeded)
        let called = await runner.calls
        XCTAssertEqual(called.first?.first, "clone")
        // 父目录应被创建
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: root.appendingPathComponent("infra").path))
    }

    func testRecloneModeDeletesAndClones() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("clone-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let existing = root.appendingPathComponent("legacy/old/.git")
        try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: true)
        let marker = root.appendingPathComponent("legacy/old/marker.txt")
        try Data().write(to: marker)

        let runner = FakeGitRunner()
        await runner.enqueue(GitResult(exitCode: 0, stdout: "", stderr: "")) // clone
        let engine = CloneEngine(runner: runner, maxConcurrent: 1, token: "tk",
                                  stripTokenAfterClone: false)
        let job = makeJob(mode: .reclone, root: root,
                          projects: [makeProject(9, "legacy/old")])

        var states: [Int: CloneItemState] = [:]
        try await engine.execute(job: job) { id, s in states[id] = s }

        XCTAssertEqual(states[9], .succeeded)
        // 原 marker 应被删除(目录被整体清除后才 clone)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
        let called = await runner.calls
        XCTAssertEqual(called.first?.first, "clone")
    }

    func testHttpsStripsTokenAfterClone() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("clone-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        let runner = FakeGitRunner()
        await runner.enqueue(GitResult(exitCode: 0, stdout: "", stderr: "")) // clone
        await runner.enqueue(GitResult(exitCode: 0, stdout: "", stderr: "")) // set-url
        let engine = CloneEngine(runner: runner, maxConcurrent: 1, token: "tk",
                                  stripTokenAfterClone: true)
        let job = makeJob(mode: .pull, root: root,
                          projects: [makeProject(4, "g/p")])

        try await engine.execute(job: job) { _, _ in }

        let called = await runner.calls
        XCTAssertEqual(called.count, 2)
        XCTAssertEqual(called[0].first, "clone")
        let cloneURL = called[0][1]
        XCTAssertTrue(cloneURL.contains("oauth2:tk@"), "got: \(cloneURL)")
        XCTAssertEqual(Array(called[1].prefix(3)), ["remote", "set-url", "origin"])
        XCTAssertFalse(called[1].last!.contains("oauth2"), "set-url should not contain creds")
    }

    func testFailingCloneSanitizesCredentialsInError() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("clone-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let runner = FakeGitRunner()
        await runner.enqueue(GitResult(
            exitCode: 128,
            stdout: "",
            stderr: "fatal: unable to access 'https://oauth2:secret@g.test/x.git/'"
        ))
        let engine = CloneEngine(runner: runner, maxConcurrent: 1, token: "secret",
                                  stripTokenAfterClone: true)
        let job = makeJob(mode: .pull, root: root,
                          projects: [makeProject(5, "x")])

        var states: [Int: CloneItemState] = [:]
        try await engine.execute(job: job) { id, s in states[id] = s }

        if case .failed(let msg) = states[5] {
            XCTAssertFalse(msg.contains("secret"), "leaked token in msg: \(msg)")
            XCTAssertTrue(msg.contains("***"))
        } else {
            XCTFail("expected failed")
        }
    }
}

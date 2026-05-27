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

    func run(_ args: [String], cwd: URL?, output: GitOutputCallback?) async throws -> GitResult {
        calls.append(args)
        guard !stubs.isEmpty else { return GitResult(exitCode: 0, stdout: "", stderr: "") }
        let result = stubs.removeFirst()
        output?(GitOutput(projectId: nil, stream: .stdout, message: result.stdout))
        output?(GitOutput(projectId: nil, stream: .stderr, message: result.stderr))
        return result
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

    private func prepareRepo(root: URL, path: String) throws -> URL {
        let repo = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(
            at: repo.appendingPathComponent(".git"),
            withIntermediateDirectories: true
        )
        return repo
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
        let cloneURL = called[0][2]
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

    func testCloneStreamsSanitizedGitLogWithProjectId() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("clone-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let runner = FakeGitRunner()
        await runner.enqueue(GitResult(
            exitCode: 0,
            stdout: "cloning https://oauth2:secret@g.test/x.git",
            stderr: "Receiving objects: 42%"
        ))
        let engine = CloneEngine(runner: runner, maxConcurrent: 1, token: "secret",
                                  stripTokenAfterClone: false)
        let job = makeJob(mode: .pull, root: root,
                          projects: [makeProject(6, "x")])
        let logs = TestGitOutputCollector()

        try await engine.execute(
            job: job,
            progress: { _, _ in },
            output: { logs.append($0) }
        )

        let entries = logs.snapshot()
        XCTAssertEqual(Set(entries.map(\.projectId)), [6])
        XCTAssertTrue(entries.contains { $0.message.contains("Receiving objects") })
        XCTAssertFalse(entries.contains { $0.message.contains("secret") }, "leaked token: \(entries)")
    }

    func testBranchSwitchUsesExistingTargetBranchWithoutFetch() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("branch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let project = makeProject(10, "common/app")
        try prepareRepo(root: root, path: project.pathWithNamespace)

        let runner = FakeGitRunner()
        await runner.enqueue(GitResult(exitCode: 0, stdout: "", stderr: "")) // status
        await runner.enqueue(GitResult(exitCode: 0, stdout: "", stderr: "")) // show-ref target
        await runner.enqueue(GitResult(exitCode: 0, stdout: "", stderr: "")) // switch
        let engine = BranchSwitchEngine(runner: runner, maxConcurrent: 1)
        let collector = TestProgressCollector()

        await engine.execute(
            projects: [project],
            rootDirectory: root,
            targetBranch: "feature/x",
            baseBranches: [project.id: "master"],
            dirtyPolicy: .skip,
            progress: { id, state in collector.record(id, state) }
        )

        XCTAssertEqual(collector.snapshot()[project.id], .succeeded)
        let calls = await runner.calls
        XCTAssertEqual(calls.map(\.first), ["status", "show-ref", "switch"])
        XCTAssertEqual(calls[2], ["switch", "feature/x"])
    }

    func testBranchSwitchCreatesMissingTargetFromRemoteBaseBranch() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("branch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let project = makeProject(11, "common/api")
        try prepareRepo(root: root, path: project.pathWithNamespace)

        let runner = FakeGitRunner()
        await runner.enqueue(GitResult(exitCode: 0, stdout: "", stderr: "")) // status
        await runner.enqueue(GitResult(exitCode: 1, stdout: "", stderr: "")) // show-ref target missing
        await runner.enqueue(GitResult(exitCode: 0, stdout: "", stderr: "")) // fetch
        await runner.enqueue(GitResult(exitCode: 0, stdout: "hash", stderr: "")) // origin/master exists
        await runner.enqueue(GitResult(exitCode: 0, stdout: "", stderr: "")) // switch -c
        let engine = BranchSwitchEngine(runner: runner, maxConcurrent: 1)
        let collector = TestProgressCollector()

        await engine.execute(
            projects: [project],
            rootDirectory: root,
            targetBranch: "feature/new",
            baseBranches: [project.id: "master"],
            dirtyPolicy: .skip,
            progress: { id, state in collector.record(id, state) }
        )

        XCTAssertEqual(collector.snapshot()[project.id], .succeeded)
        let calls = await runner.calls
        XCTAssertEqual(calls.map(\.first), ["status", "show-ref", "fetch", "rev-parse", "switch"])
        XCTAssertEqual(calls[4], ["switch", "-c", "feature/new", "origin/master"])
    }

    func testBranchSwitchSkipsDirtyRepoWhenPolicyIsSkip() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("branch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let project = makeProject(12, "common/dirty")
        try prepareRepo(root: root, path: project.pathWithNamespace)

        let runner = FakeGitRunner()
        await runner.enqueue(GitResult(exitCode: 0, stdout: " M file.txt", stderr: "")) // status
        let engine = BranchSwitchEngine(runner: runner, maxConcurrent: 1)
        let collector = TestProgressCollector()

        await engine.execute(
            projects: [project],
            rootDirectory: root,
            targetBranch: "feature/new",
            baseBranches: [project.id: "master"],
            dirtyPolicy: .skip,
            progress: { id, state in collector.record(id, state) }
        )

        XCTAssertEqual(collector.snapshot()[project.id], .skipped)
        let calls = await runner.calls
        XCTAssertEqual(calls.map(\.first), ["status"])
    }

    func testBranchSwitchStashesDirtyRepoBeforeContinuing() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("branch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let project = makeProject(13, "common/stash")
        try prepareRepo(root: root, path: project.pathWithNamespace)

        let runner = FakeGitRunner()
        await runner.enqueue(GitResult(exitCode: 0, stdout: " M file.txt", stderr: "")) // status
        await runner.enqueue(GitResult(exitCode: 0, stdout: "Saved working directory", stderr: "")) // stash
        await runner.enqueue(GitResult(exitCode: 0, stdout: "", stderr: "")) // show-ref target exists
        await runner.enqueue(GitResult(exitCode: 0, stdout: "", stderr: "")) // switch
        let engine = BranchSwitchEngine(runner: runner, maxConcurrent: 1)
        let collector = TestProgressCollector()

        await engine.execute(
            projects: [project],
            rootDirectory: root,
            targetBranch: "feature/new",
            baseBranches: [project.id: "master"],
            dirtyPolicy: .stash,
            progress: { id, state in collector.record(id, state) }
        )

        XCTAssertEqual(collector.snapshot()[project.id], .succeeded)
        let calls = await runner.calls
        XCTAssertEqual(calls.map(\.first), ["status", "stash", "show-ref", "switch"])
        XCTAssertEqual(Array(calls[1].prefix(4)), ["stash", "push", "-u", "-m"])
    }

    func testBranchSwitchDiscardsDirtyRepoBeforeContinuing() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("branch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let project = makeProject(14, "common/discard")
        try prepareRepo(root: root, path: project.pathWithNamespace)

        let runner = FakeGitRunner()
        await runner.enqueue(GitResult(exitCode: 0, stdout: " M file.txt", stderr: "")) // status
        await runner.enqueue(GitResult(exitCode: 0, stdout: "", stderr: "")) // reset
        await runner.enqueue(GitResult(exitCode: 0, stdout: "", stderr: "")) // clean
        await runner.enqueue(GitResult(exitCode: 0, stdout: "", stderr: "")) // show-ref target exists
        await runner.enqueue(GitResult(exitCode: 0, stdout: "", stderr: "")) // switch
        let engine = BranchSwitchEngine(runner: runner, maxConcurrent: 1)
        let collector = TestProgressCollector()

        await engine.execute(
            projects: [project],
            rootDirectory: root,
            targetBranch: "feature/new",
            baseBranches: [project.id: "master"],
            dirtyPolicy: .discard,
            progress: { id, state in collector.record(id, state) }
        )

        XCTAssertEqual(collector.snapshot()[project.id], .succeeded)
        let calls = await runner.calls
        XCTAssertEqual(calls.map(\.first), ["status", "reset", "clean", "show-ref", "switch"])
        XCTAssertEqual(calls[1], ["reset", "--hard"])
        XCTAssertEqual(calls[2], ["clean", "-fd"])
    }
}

private final class TestGitOutputCollector: @unchecked Sendable {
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

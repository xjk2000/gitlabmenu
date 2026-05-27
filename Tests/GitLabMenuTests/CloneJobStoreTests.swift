import XCTest
@testable import GitLabMenu

@MainActor
final class CloneJobStoreTests: XCTestCase {

    func testAppendLogStoresEntriesByProject() {
        let store = CloneJobStore()
        let job = makeJob(projects: [
            makeProject(1, "group/app"),
            makeProject(2, "group/lib")
        ])

        store.reset(job: job)
        store.appendLog(GitOutput(projectId: 1, stream: .stdout, message: "Receiving objects: 42%"))
        store.appendLog(GitOutput(projectId: 2, stream: .stderr, message: "remote: counting"))
        store.appendLog(GitOutput(projectId: nil, stream: .stdout, message: "ignored"))

        XCTAssertEqual(store.logs[1]?.map(\.message), ["Receiving objects: 42%"])
        XCTAssertEqual(store.logs[2]?.map(\.message), ["remote: counting"])
        XCTAssertEqual(store.logs.count, 2)
    }

    func testCancelMarksOnlyPendingAndRunningProjectsAsCancelled() {
        let store = CloneJobStore()
        let job = makeJob(projects: [
            makeProject(1, "group/app"),
            makeProject(2, "group/lib"),
            makeProject(3, "group/done")
        ])

        store.reset(job: job)
        store.update(projectId: 1, state: .running)
        store.update(projectId: 3, state: .succeeded)

        store.cancel()

        XCTAssertTrue(store.isCancelling)
        XCTAssertEqual(store.progress[1], .failed("已取消"))
        XCTAssertEqual(store.progress[2], .failed("已取消"))
        XCTAssertEqual(store.progress[3], .succeeded)
        XCTAssertEqual(store.errors[1], "已取消")
        XCTAssertEqual(store.errors[2], "已取消")
        XCTAssertTrue(store.logs[1]?.contains { $0.message == "已请求取消同步" } == true)
    }

    private func makeProject(_ id: Int, _ ns: String) -> GLProject {
        GLProject(
            id: id,
            instanceId: UUID(),
            pathWithNamespace: ns,
            name: ns.split(separator: "/").last.map(String.init) ?? ns,
            httpUrlToRepo: URL(string: "https://gitlab.example.com/\(ns).git")!,
            sshUrlToRepo: URL(string: "git@gitlab.example.com:\(ns).git")!,
            defaultBranch: "main",
            lastActivityAt: nil,
            webURL: URL(string: "https://gitlab.example.com/\(ns)")!
        )
    }

    private func makeJob(projects: [GLProject]) -> CloneJob {
        let instance = GitLabInstance(
            id: UUID(),
            name: "test",
            baseURL: URL(string: "https://gitlab.example.com")!,
            defaultCloneRoot: FileManager.default.temporaryDirectory,
            cloneProtocol: .https
        )
        return CloneJob(
            projects: projects,
            mode: .pull,
            rootDirectory: FileManager.default.temporaryDirectory,
            instance: instance
        )
    }
}

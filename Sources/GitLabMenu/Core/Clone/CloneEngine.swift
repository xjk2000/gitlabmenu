import Foundation

actor CloneEngine {
    private let runner: GitRunning
    private let maxConcurrent: Int
    private let token: String
    private let stripTokenAfterClone: Bool

    init(runner: GitRunning, maxConcurrent: Int,
         token: String, stripTokenAfterClone: Bool) {
        self.runner = runner
        self.maxConcurrent = max(1, maxConcurrent)
        self.token = token
        self.stripTokenAfterClone = stripTokenAfterClone
    }

    /// 执行整个 Job。progress 回调在 actor 内串行触发(顺序按完成顺序)。
    func execute(job: CloneJob, progress: @escaping CloneProgressCallback) async throws {
        try FileManager.default.createDirectory(
            at: job.rootDirectory, withIntermediateDirectories: true
        )

        let sem = AsyncSemaphore(value: maxConcurrent)
        await withTaskGroup(of: Void.self) { group in
            for project in job.projects {
                group.addTask { [self] in
                    await sem.wait()
                    progress(project.id, .running)
                    let state = await self.processOne(project: project, job: job)
                    progress(project.id, state)
                    await sem.signal()
                }
            }
        }
    }

    // MARK: - Per project

    private func processOne(project: GLProject, job: CloneJob) async -> CloneItemState {
        let target = job.rootDirectory
            .appendingPathComponent(project.pathWithNamespace)
        let gitDir = target.appendingPathComponent(".git")
        let exists = FileManager.default.fileExists(atPath: gitDir.path)

        do {
            switch (job.mode, exists) {
            case (.skip, true):
                return .skipped
            case (.skip, false), (.pull, false), (.reclone, false):
                return try await doClone(project: project, target: target,
                                          protocolKind: job.instance.cloneProtocol)
            case (.pull, true):
                return try await doPull(target: target)
            case (.reclone, true):
                try FileManager.default.removeItem(at: target)
                return try await doClone(project: project, target: target,
                                          protocolKind: job.instance.cloneProtocol)
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func doClone(project: GLProject, target: URL,
                          protocolKind: CloneProtocol) async throws -> CloneItemState {
        let parent = target.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: parent, withIntermediateDirectories: true
        )
        let urlString = CloneURLBuilder.cloneURL(
            for: project, protocolKind: protocolKind, token: token
        )
        let result = try await runner.run(
            ["clone", urlString, target.path], cwd: nil
        )
        guard result.succeeded else {
            return .failed(sanitize(result.stderr))
        }
        if protocolKind == .https && stripTokenAfterClone {
            let stripped = CloneURLBuilder.stripCredentials(urlString)
            _ = try? await runner.run(
                ["remote", "set-url", "origin", stripped], cwd: target
            )
        }
        return .succeeded
    }

    private func doPull(target: URL) async throws -> CloneItemState {
        let fetch = try await runner.run(
            ["fetch", "--all", "--prune"], cwd: target
        )
        if !fetch.succeeded { return .failed(sanitize(fetch.stderr)) }
        let pull = try await runner.run(
            ["pull", "--ff-only"], cwd: target
        )
        return pull.succeeded ? .succeeded : .failed(sanitize(pull.stderr))
    }

    /// 移除任何形式的 https://user:pass@... 凭证后再展示
    private func sanitize(_ s: String) -> String {
        let pattern = #"https://[^/\s]+:[^@\s]+@"#
        return s.replacingOccurrences(of: pattern, with: "https://***@",
                                       options: .regularExpression)
    }
}

/// 简单的 async 信号量
actor AsyncSemaphore {
    private var permits: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(value: Int) { self.permits = value }

    func wait() async {
        if permits > 0 { permits -= 1; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func signal() {
        if let w = waiters.first {
            waiters.removeFirst()
            w.resume()
        } else {
            permits += 1
        }
    }
}

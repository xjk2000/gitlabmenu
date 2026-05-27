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
    func execute(job: CloneJob,
                 progress: @escaping CloneProgressCallback,
                 output: CloneLogCallback? = nil) async throws {
        try FileManager.default.createDirectory(
            at: job.rootDirectory, withIntermediateDirectories: true
        )

        let sem = AsyncSemaphore(value: maxConcurrent)
        await withTaskGroup(of: Void.self) { group in
            for project in job.projects {
                group.addTask { [self] in
                    await sem.wait()
                    if Task.isCancelled {
                        await sem.signal()
                        return
                    }
                    progress(project.id, .running)
                    let state = await self.processOne(project: project, job: job, output: output)
                    progress(project.id, state)
                    await sem.signal()
                }
            }
        }
    }

    // MARK: - Per project

    private func processOne(project: GLProject,
                            job: CloneJob,
                            output: CloneLogCallback?) async -> CloneItemState {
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
                                          protocolKind: job.instance.cloneProtocol,
                                          output: output)
            case (.pull, true):
                return try await doPull(project: project, target: target, output: output)
            case (.reclone, true):
                try FileManager.default.removeItem(at: target)
                return try await doClone(project: project, target: target,
                                          protocolKind: job.instance.cloneProtocol,
                                          output: output)
            }
        } catch is CancellationError {
            return .failed("已取消")
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func doClone(project: GLProject, target: URL,
                         protocolKind: CloneProtocol,
                         output: CloneLogCallback?) async throws -> CloneItemState {
        let parent = target.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: parent, withIntermediateDirectories: true
        )
        let urlString = CloneURLBuilder.cloneURL(
            for: project, protocolKind: protocolKind, token: token
        )
        let result = try await runner.run(
            ["clone", "--progress", urlString, target.path],
            cwd: nil,
            output: projectOutput(project.id, output)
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

    private func doPull(project: GLProject,
                        target: URL,
                        output: CloneLogCallback?) async throws -> CloneItemState {
        let fetch = try await runner.run(
            ["fetch", "--all", "--prune", "--progress"],
            cwd: target,
            output: projectOutput(project.id, output)
        )
        if !fetch.succeeded { return .failed(sanitize(fetch.stderr)) }
        let pull = try await runner.run(
            ["pull", "--ff-only", "--progress"],
            cwd: target,
            output: projectOutput(project.id, output)
        )
        return pull.succeeded ? .succeeded : .failed(sanitize(pull.stderr))
    }

    /// 移除任何形式的 https://user:pass@... 凭证后再展示
    private func sanitize(_ s: String) -> String {
        let pattern = #"https://[^/\s]+:[^@\s]+@"#
        return s.replacingOccurrences(of: pattern, with: "https://***@",
                                       options: .regularExpression)
    }

    private func projectOutput(_ projectId: Int,
                               _ output: CloneLogCallback?) -> GitOutputCallback? {
        guard let output else { return nil }
        return { [token] entry in
            output(GitOutput(
                projectId: projectId,
                stream: entry.stream,
                message: Self.sanitizeMessage(entry.message, token: token)
            ))
        }
    }

    private static func sanitizeMessage(_ message: String, token: String) -> String {
        var sanitized = message.replacingOccurrences(
            of: #"https://[^/\s]+:[^@\s]+@"#,
            with: "https://***@",
            options: .regularExpression
        )
        if !token.isEmpty {
            sanitized = sanitized.replacingOccurrences(of: token, with: "***")
        }
        return sanitized
    }
}

actor BranchSwitchEngine {
    private let runner: GitRunning
    private let maxConcurrent: Int

    init(runner: GitRunning, maxConcurrent: Int) {
        self.runner = runner
        self.maxConcurrent = max(1, maxConcurrent)
    }

    func execute(projects: [GLProject],
                 rootDirectory: URL,
                 targetBranch: String,
                 baseBranches: [Int: String],
                 dirtyPolicy: DirtyWorktreePolicy,
                 progress: @escaping CloneProgressCallback,
                 output: CloneLogCallback? = nil) async {
        let sem = AsyncSemaphore(value: maxConcurrent)
        await withTaskGroup(of: Void.self) { group in
            for project in projects {
                group.addTask { [self] in
                    await sem.wait()
                    if Task.isCancelled {
                        await sem.signal()
                        return
                    }
                    progress(project.id, .running)
                    let baseBranch = baseBranches[project.id] ?? project.defaultBranch ?? "main"
                    let state = await self.processOne(
                        project: project,
                        rootDirectory: rootDirectory,
                        targetBranch: targetBranch,
                        baseBranch: baseBranch,
                        dirtyPolicy: dirtyPolicy,
                        output: output
                    )
                    progress(project.id, state)
                    await sem.signal()
                }
            }
        }
    }

    private func processOne(project: GLProject,
                            rootDirectory: URL,
                            targetBranch: String,
                            baseBranch: String,
                            dirtyPolicy: DirtyWorktreePolicy,
                            output: CloneLogCallback?) async -> CloneItemState {
        let repo = rootDirectory.appendingPathComponent(project.pathWithNamespace)
        let gitDir = repo.appendingPathComponent(".git")
        guard FileManager.default.fileExists(atPath: gitDir.path) else {
            emit("本地仓库不存在，请先同步/克隆", projectId: project.id, stream: .stderr, output: output)
            return .skipped
        }

        let target = targetBranch.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = baseBranch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return .failed("目标分支不能为空") }
        guard !base.isEmpty else { return .failed("基准分支不能为空") }

        do {
            if try await hasDirtyWorktree(repo: repo, projectId: project.id, output: output) {
                switch dirtyPolicy {
                case .skip:
                    emit("存在未提交改动，已按策略跳过", projectId: project.id, stream: .stderr, output: output)
                    return .skipped
                case .stash:
                    let message = "GitLabMenu before switch to \(target) \(Self.timestamp())"
                    let stash = try await runner.run(
                        ["stash", "push", "-u", "-m", message],
                        cwd: repo,
                        output: projectOutput(project.id, output)
                    )
                    guard stash.succeeded else { return .failed(clean(stash.stderr)) }
                case .discard:
                    let reset = try await runner.run(
                        ["reset", "--hard"],
                        cwd: repo,
                        output: projectOutput(project.id, output)
                    )
                    guard reset.succeeded else { return .failed(clean(reset.stderr)) }
                    let cleanResult = try await runner.run(
                        ["clean", "-fd"],
                        cwd: repo,
                        output: projectOutput(project.id, output)
                    )
                    guard cleanResult.succeeded else { return .failed(clean(cleanResult.stderr)) }
                }
            }

            if try await localBranchExists(target, repo: repo, projectId: project.id, output: output) {
                let switched = try await runner.run(
                    ["switch", target],
                    cwd: repo,
                    output: projectOutput(project.id, output)
                )
                return switched.succeeded ? .succeeded : .failed(clean(switched.stderr))
            }

            let fetch = try await runner.run(
                ["fetch", "origin", "--prune", "--progress"],
                cwd: repo,
                output: projectOutput(project.id, output)
            )
            guard fetch.succeeded else { return .failed(clean(fetch.stderr)) }

            guard let sourceRef = try await sourceRef(
                for: base,
                repo: repo,
                projectId: project.id,
                output: output
            ) else {
                return .failed("找不到基准分支 origin/\(base) 或本地 \(base)")
            }

            let created = try await runner.run(
                ["switch", "-c", target, sourceRef],
                cwd: repo,
                output: projectOutput(project.id, output)
            )
            return created.succeeded ? .succeeded : .failed(clean(created.stderr))
        } catch is CancellationError {
            return .failed("已取消")
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func hasDirtyWorktree(repo: URL,
                                  projectId: Int,
                                  output: CloneLogCallback?) async throws -> Bool {
        let result = try await runner.run(
            ["status", "--porcelain"],
            cwd: repo,
            output: projectOutput(projectId, output)
        )
        guard result.succeeded else { throw BranchSwitchError.git(clean(result.stderr)) }
        return !result.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func localBranchExists(_ branch: String,
                                   repo: URL,
                                   projectId: Int,
                                   output: CloneLogCallback?) async throws -> Bool {
        let result = try await runner.run(
            ["show-ref", "--verify", "--quiet", "refs/heads/\(branch)"],
            cwd: repo,
            output: projectOutput(projectId, output)
        )
        return result.succeeded
    }

    private func sourceRef(for baseBranch: String,
                           repo: URL,
                           projectId: Int,
                           output: CloneLogCallback?) async throws -> String? {
        let remoteRef = "origin/\(baseBranch)"
        let remote = try await runner.run(
            ["rev-parse", "--verify", "--quiet", remoteRef],
            cwd: repo,
            output: projectOutput(projectId, output)
        )
        if remote.succeeded { return remoteRef }

        let local = try await runner.run(
            ["rev-parse", "--verify", "--quiet", baseBranch],
            cwd: repo,
            output: projectOutput(projectId, output)
        )
        return local.succeeded ? baseBranch : nil
    }

    private func projectOutput(_ projectId: Int,
                               _ output: CloneLogCallback?) -> GitOutputCallback? {
        guard let output else { return nil }
        return { entry in
            output(GitOutput(
                projectId: projectId,
                stream: entry.stream,
                message: entry.message
            ))
        }
    }

    private func emit(_ message: String,
                      projectId: Int,
                      stream: GitOutputStream,
                      output: CloneLogCallback?) {
        output?(GitOutput(projectId: projectId, stream: stream, message: message))
    }

    private func clean(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Git 命令执行失败" : trimmed
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: Date())
    }
}

private enum BranchSwitchError: LocalizedError {
    case git(String)

    var errorDescription: String? {
        switch self {
        case .git(let message): return message
        }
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

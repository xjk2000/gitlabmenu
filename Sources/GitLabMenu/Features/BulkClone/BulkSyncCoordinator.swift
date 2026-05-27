import Foundation

@MainActor
struct BulkSyncCoordinator {
    let settings: SettingsStore
    let projects: ProjectStore
    let jobs: CloneJobStore

    /// 触发指定项目集的同步。projectsToSync 为空则视为"该实例全部"。
    @discardableResult
    func sync(in instance: GitLabInstance,
              mode: CloneMode,
              projectsToSync: [GLProject] = []) async -> Bool {
        guard let token = settings.token(for: instance.id) else { return false }

        var chosen = projectsToSync
        if chosen.isEmpty {
            if projects.projects(for: instance.id).isEmpty {
                await projects.reload(instance: instance, token: token)
            }
            chosen = projects.projects(for: instance.id)
        }
        guard !chosen.isEmpty else { return false }

        let job = CloneJob(
            projects: chosen,
            mode: mode,
            rootDirectory: instance.defaultCloneRoot,
            instance: instance
        )
        jobs.reset(job: job)
        let cloneCfg = settings.config.clone
        let engine = CloneEngine(
            runner: GitRunner(),
            maxConcurrent: cloneCfg.maxConcurrency,
            token: token,
            stripTokenAfterClone: cloneCfg.stripTokenAfterClone
        )
        let task = Task.detached(priority: .userInitiated) { [jobs] in
            try? await engine.execute(
                job: job,
                progress: { id, state in
                    Task { @MainActor in jobs.update(projectId: id, state: state) }
                },
                output: { entry in
                    Task { @MainActor in jobs.appendLog(entry) }
                }
            )
            await MainActor.run { jobs.finish() }
        }
        jobs.setTask(task)
        return true
    }
}

@MainActor
struct BulkBranchSwitchCoordinator {
    let settings: SettingsStore
    let jobs: CloneJobStore

    @discardableResult
    func switchBranches(in instance: GitLabInstance,
                        projectsToSwitch: [GLProject],
                        targetBranch: String,
                        baseBranches: [Int: String],
                        dirtyPolicy: DirtyWorktreePolicy) async -> Bool {
        let target = targetBranch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !projectsToSwitch.isEmpty, !target.isEmpty else { return false }

        let job = CloneJob(
            projects: projectsToSwitch,
            mode: .pull,
            rootDirectory: instance.defaultCloneRoot,
            instance: instance,
            title: "切分支进度",
            cancelTitle: "取消切分支"
        )
        jobs.reset(job: job)

        let engine = BranchSwitchEngine(
            runner: GitRunner(),
            maxConcurrent: settings.config.clone.maxConcurrency
        )
        let task = Task.detached(priority: .userInitiated) { [jobs] in
            await engine.execute(
                projects: projectsToSwitch,
                rootDirectory: instance.defaultCloneRoot,
                targetBranch: target,
                baseBranches: baseBranches,
                dirtyPolicy: dirtyPolicy,
                progress: { id, state in
                    Task { @MainActor in jobs.update(projectId: id, state: state) }
                },
                output: { entry in
                    Task { @MainActor in jobs.appendLog(entry) }
                }
            )
            await MainActor.run { jobs.finish() }
        }
        jobs.setTask(task)
        return true
    }
}

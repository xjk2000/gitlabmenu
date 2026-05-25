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
        Task.detached(priority: .userInitiated) { [jobs] in
            try? await engine.execute(job: job) { id, state in
                Task { @MainActor in jobs.update(projectId: id, state: state) }
            }
            await MainActor.run { jobs.finish() }
        }
        return true
    }
}

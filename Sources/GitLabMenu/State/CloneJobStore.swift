import Foundation
import Observation

@Observable
@MainActor
final class CloneJobStore {
    var currentJob: CloneJob?
    /// projectId -> 状态
    var progress: [Int: CloneItemState] = [:]
    /// projectId -> stderr 摘要(失败时填)
    var errors: [Int: String] = [:]
    var isRunning: Bool = false

    func reset(job: CloneJob) {
        currentJob = job
        progress = Dictionary(uniqueKeysWithValues:
            job.projects.map { ($0.id, .pending) })
        errors = [:]
        isRunning = true
    }

    func update(projectId: Int, state: CloneItemState) {
        progress[projectId] = state
        if case .failed(let msg) = state { errors[projectId] = msg }
    }

    func finish() {
        isRunning = false
    }

    var summary: (success: Int, failed: Int, skipped: Int) {
        var s = 0, f = 0, k = 0
        for v in progress.values {
            switch v {
            case .succeeded: s += 1
            case .failed:    f += 1
            case .skipped:   k += 1
            default: break
            }
        }
        return (s, f, k)
    }
}

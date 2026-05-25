import Foundation

enum CloneItemState: Equatable, Sendable {
    case pending
    case running
    case succeeded
    case failed(String)
    case skipped
}

struct CloneJob: Identifiable {
    let id: UUID = UUID()
    let projects: [GLProject]
    let mode: CloneMode
    let rootDirectory: URL
    let instance: GitLabInstance
    var progress: [Int: CloneItemState] = [:]
}

import Foundation

struct GitResult: Equatable {
    let exitCode: Int32
    let stdout: String
    let stderr: String
    var succeeded: Bool { exitCode == 0 }
}

protocol GitRunning: Sendable {
    func run(_ args: [String], cwd: URL?) async throws -> GitResult
}

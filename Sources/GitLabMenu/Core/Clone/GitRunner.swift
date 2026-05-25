import Foundation

final class GitRunner: GitRunning, @unchecked Sendable {
    private let gitPath: String

    init(gitPath: String = "/usr/bin/git") {
        self.gitPath = gitPath
    }

    func run(_ args: [String], cwd: URL?) async throws -> GitResult {
        try await withCheckedThrowingContinuation { cont in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: gitPath)
            process.arguments = args
            if let cwd { process.currentDirectoryURL = cwd }

            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe

            var env = ProcessInfo.processInfo.environment
            env["GIT_TERMINAL_PROMPT"] = "0"
            process.environment = env

            // 异步累积输出,避免 pipe buffer 满导致死锁
            let outBuffer = OutputBuffer()
            let errBuffer = OutputBuffer()

            outPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                } else {
                    outBuffer.append(data)
                }
            }
            errPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                } else {
                    errBuffer.append(data)
                }
            }

            process.terminationHandler = { proc in
                // 确保读尽剩余数据并清理 handler
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                if let rest = try? outPipe.fileHandleForReading.readToEnd() {
                    outBuffer.append(rest)
                }
                if let rest = try? errPipe.fileHandleForReading.readToEnd() {
                    errBuffer.append(rest)
                }
                let out = String(data: outBuffer.snapshot(), encoding: .utf8) ?? ""
                let err = String(data: errBuffer.snapshot(), encoding: .utf8) ?? ""
                cont.resume(returning: GitResult(
                    exitCode: proc.terminationStatus,
                    stdout: out,
                    stderr: err
                ))
            }

            do {
                try process.run()
            } catch {
                // 防御性清除 handler,避免 double resume
                process.terminationHandler = nil
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                cont.resume(throwing: error)
            }
        }
    }
}

/// 线程安全的 Data 累积容器(readabilityHandler 在内部队列回调,需要锁)
private final class OutputBuffer: @unchecked Sendable {
    private var data = Data()
    private let lock = NSLock()

    func append(_ d: Data) {
        lock.lock(); defer { lock.unlock() }
        data.append(d)
    }

    func snapshot() -> Data {
        lock.lock(); defer { lock.unlock() }
        return data
    }
}

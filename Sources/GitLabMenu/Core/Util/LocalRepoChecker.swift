import Foundation

enum LocalRepoChecker {
    /// 判断 root/pathWithNamespace/.git 是否存在
    static func isCloned(rootDirectory: URL, pathWithNamespace: String) -> Bool {
        let dir = rootDirectory
            .appendingPathComponent(pathWithNamespace)
            .appendingPathComponent(".git")
        return FileManager.default.fileExists(atPath: dir.path)
    }
}

import XCTest
@testable import GitLabMenu

final class SettingsStoreTests: XCTestCase {

    private var tmpDir: URL!
    private var configFile: ConfigFile!
    private var keychain: KeychainHelper!

    override func setUpWithError() throws {
        tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("GLM-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        configFile = ConfigFile(url: tmpDir.appendingPathComponent("config.json"))
        keychain = KeychainHelper(service: "GLMTests-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmpDir)
        try? keychain.removeAll()
    }

    func testInitialEmpty() throws {
        let store = try SettingsStore(configFile: configFile, keychain: keychain)
        XCTAssertEqual(store.config.instances.count, 0)
    }

    func testAddInstanceSavesConfigAndKeychain() throws {
        let store = try SettingsStore(configFile: configFile, keychain: keychain)
        let inst = GitLabInstance.placeholder
        try store.addInstance(inst, token: "tk-1")
        XCTAssertEqual(store.config.instances.count, 1)
        XCTAssertEqual(try keychain.get(inst.id.uuidString), "tk-1")
        // 重新加载验证持久化
        let reloaded = try SettingsStore(configFile: configFile, keychain: keychain)
        XCTAssertEqual(reloaded.config.instances.count, 1)
        XCTAssertEqual(reloaded.token(for: inst.id), "tk-1")
    }

    func testRemoveInstanceClearsKeychain() throws {
        let store = try SettingsStore(configFile: configFile, keychain: keychain)
        let inst = GitLabInstance.placeholder
        try store.addInstance(inst, token: "tk-1")
        try store.removeInstance(id: inst.id)
        XCTAssertEqual(store.config.instances.count, 0)
        XCTAssertNil(try keychain.get(inst.id.uuidString))
    }

    func testUpsertMonitorTargetPersistsBranch() throws {
        let store = try SettingsStore(configFile: configFile, keychain: keychain)
        let inst = GitLabInstance.placeholder
        let project = GLProject(
            id: 42,
            instanceId: inst.id,
            pathWithNamespace: "group/app",
            name: "app",
            httpUrlToRepo: URL(string: "https://gitlab.example.com/group/app.git")!,
            sshUrlToRepo: URL(string: "git@gitlab.example.com:group/app.git")!,
            defaultBranch: "main",
            lastActivityAt: nil,
            webURL: URL(string: "https://gitlab.example.com/group/app")!
        )

        try store.addInstance(inst, token: "tk-1")
        try store.upsertMonitorTarget(project: project, branch: "release")

        XCTAssertEqual(store.config.monitor.targets.first?.branch, "release")
        let reloaded = try SettingsStore(configFile: configFile, keychain: keychain)
        XCTAssertEqual(reloaded.config.monitor.targets.first?.pathWithNamespace, "group/app")
        XCTAssertEqual(reloaded.config.monitor.targets.first?.branch, "release")
    }
}

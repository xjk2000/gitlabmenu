import XCTest
@testable import GitLabMenu

final class ConfigFileTests: XCTestCase {

    private var tmpDir: URL!

    override func setUpWithError() throws {
        tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("GitLabMenuTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmpDir)
    }

    func testLoadMissingFileReturnsDefault() throws {
        let url = tmpDir.appendingPathComponent("config.json")
        let store = ConfigFile(url: url)
        let cfg = try store.load()
        XCTAssertEqual(cfg, AppConfig.defaultEmpty)
    }

    func testSaveThenLoadRoundtrip() throws {
        let url = tmpDir.appendingPathComponent("config.json")
        let store = ConfigFile(url: url)
        var cfg = AppConfig.defaultEmpty
        cfg.instances = [GitLabInstance.placeholder]
        try store.save(cfg)
        let loaded = try store.load()
        XCTAssertEqual(loaded.instances.first?.name, "新实例")
    }

    func testSaveSetsFilePermissions0600() throws {
        let url = tmpDir.appendingPathComponent("config.json")
        let store = ConfigFile(url: url)
        try store.save(.defaultEmpty)
        let perms = try FileManager.default
            .attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(perms?.intValue, 0o600)
    }
}

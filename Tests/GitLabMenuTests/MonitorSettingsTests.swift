import XCTest
@testable import GitLabMenu

final class MonitorSettingsTests: XCTestCase {
    func testAppConfigRoundtripsMonitorTargetsWithWatches() throws {
        var config = AppConfig.defaultEmpty
        let instanceId = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let fixedId = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
        let regexId = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
        config.monitor = MonitorSettings(
            pollIntervalSeconds: 45,
            targets: [
                MonitorTarget(
                    instanceId: instanceId,
                    projectId: 42,
                    name: "app",
                    pathWithNamespace: "group/app",
                    watches: [
                        MonitorBranchWatch(id: fixedId, selector: .fixed("main")),
                        MonitorBranchWatch(
                            id: regexId,
                            selector: .fixed("master"),
                            ciSelector: .regex("^release-\\d{8}-\\d{2}$"),
                            role: .production
                        )
                    ]
                )
            ]
        )

        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(AppConfig.self, from: data)

        XCTAssertEqual(decoded.monitor.pollIntervalSeconds, 45)
        XCTAssertEqual(decoded.monitor.targets.first?.projectId, 42)
        XCTAssertEqual(decoded.monitor.targets.first?.watches, [
            MonitorBranchWatch(id: fixedId, selector: .fixed("main")),
            MonitorBranchWatch(
                id: regexId,
                selector: .fixed("master"),
                ciSelector: .regex("^release-\\d{8}-\\d{2}$"),
                role: .production
            )
        ])
        XCTAssertEqual(decoded.monitor.targets.first?.branch, "main")
    }

    func testMonitorTargetDecodesLegacySingleBranchAsBranches() throws {
        let json = """
        {
          "instanceId": "11111111-1111-1111-1111-111111111111",
          "projectId": 42,
          "name": "app",
          "pathWithNamespace": "group/app",
          "branch": "release/2026.05"
        }
        """

        let target = try JSONDecoder().decode(MonitorTarget.self, from: Data(json.utf8))

        XCTAssertEqual(target.branches, ["release/2026.05"])
        XCTAssertEqual(target.branch, "release/2026.05")
        XCTAssertEqual(target.watches.first?.selector, .fixed("release/2026.05"))
    }

    func testMonitorTargetDecodesLegacyBranchesAsFixedWatches() throws {
        let json = """
        {
          "instanceId": "11111111-1111-1111-1111-111111111111",
          "projectId": 42,
          "name": "app",
          "pathWithNamespace": "group/app",
          "branches": ["main", "release/2026.05"]
        }
        """

        let target = try JSONDecoder().decode(MonitorTarget.self, from: Data(json.utf8))

        XCTAssertEqual(target.watches.map(\.selector), [
            .fixed("main"),
            .fixed("release/2026.05")
        ])
    }

    func testMonitorSettingsUpsertsTargetPerInstanceAndProjectWithWatches() {
        let instanceId = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        var settings = MonitorSettings()
        let project = GLProject(
            id: 42,
            instanceId: instanceId,
            pathWithNamespace: "group/app",
            name: "app",
            httpUrlToRepo: URL(string: "https://g.test/group/app.git")!,
            sshUrlToRepo: URL(string: "git@g.test:group/app.git")!,
            defaultBranch: "main",
            lastActivityAt: nil,
            webURL: URL(string: "https://g.test/group/app")!
        )

        settings.upsert(project: project, branches: ["main"])
        settings.upsert(project: project, watches: [
            MonitorBranchWatch(selector: .rule(prefix: "test", separator: "-", format: .yyyymmdd)),
            MonitorBranchWatch(selector: .fixed("release"))
        ])

        XCTAssertEqual(settings.targets.count, 1)
        XCTAssertEqual(settings.targets[0].watches.map(\.selector), [
            .rule(prefix: "test", separator: "-", format: .yyyymmdd),
            .fixed("release")
        ])
    }

    func testMonitorBranchWatchRoleRoundtripAndLegacyDefault() throws {
        let watch = MonitorBranchWatch(
            id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
            selector: .fixed("master"),
            role: .production
        )

        let data = try JSONEncoder().encode(watch)
        let decoded = try JSONDecoder().decode(MonitorBranchWatch.self, from: data)
        XCTAssertEqual(decoded, watch)

        let legacyJSON = """
        {
          "id": "33333333-3333-3333-3333-333333333333",
          "selector": {
            "type": "fixed",
            "value": "main"
          }
        }
        """
        let legacy = try JSONDecoder().decode(MonitorBranchWatch.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(legacy.role, .custom)
        XCTAssertEqual(legacy.selector, .fixed("main"))
    }

    func testUpsertBranchesAssignsProductionAndTestingRoles() {
        let instanceId = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        var settings = MonitorSettings()
        settings.upsert(
            project: GLProject(
                id: 42,
                instanceId: instanceId,
                pathWithNamespace: "group/app",
                name: "app",
                httpUrlToRepo: URL(string: "https://g.test/group/app.git")!,
                sshUrlToRepo: URL(string: "git@g.test:group/app.git")!,
                defaultBranch: "master",
                lastActivityAt: nil,
                webURL: URL(string: "https://g.test/group/app")!
            ),
            branches: ["master", "test-20260525"]
        )

        XCTAssertEqual(settings.targets[0].watches.map(\.role), [.production, .testing])
        XCTAssertEqual(settings.targets[0].productionWatch?.selector, .fixed("master"))
        XCTAssertEqual(settings.targets[0].testingWatch?.selector, .fixed("test-20260525"))
    }

    func testRuleSelectorSupportsEmptySeparatorAndLegacyDashDefault() throws {
        let selector = BranchSelector.rule(prefix: "test", separator: "", format: .yyyymmdd)
        XCTAssertEqual(selector.displayHint, "test...")
        XCTAssertEqual(selector.compiledRegex, "^test\\d{8}$")
        XCTAssertEqual(selector.searchPrefix, "test")

        let legacyJSON = """
        {
          "type": "rule",
          "prefix": "test",
          "format": "yyyymmdd"
        }
        """
        let legacy = try JSONDecoder().decode(BranchSelector.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(legacy, .rule(prefix: "test", separator: "-", format: .yyyymmdd))
    }
}

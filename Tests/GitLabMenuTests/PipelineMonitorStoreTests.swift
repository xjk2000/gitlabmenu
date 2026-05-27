import XCTest
@testable import GitLabMenu

final class PipelineMonitorStoreTests: XCTestCase {
    func testRefreshAllStoresStatusForConfiguredWatches() async {
        let instanceId = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let instance = makeInstance(id: instanceId)
        var config = AppConfig.defaultEmpty
        config.instances = [instance]
        let mainWatch = MonitorBranchWatch(
            id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
            selector: .fixed("main")
        )
        let releaseWatch = MonitorBranchWatch(
            id: UUID(uuidString: "33333333-3333-3333-3333-333333333333")!,
            selector: .fixed("release")
        )
        let target = MonitorTarget(
            instanceId: instanceId,
            projectId: 42,
            name: "app",
            pathWithNamespace: "group/app",
            watches: [mainWatch, releaseWatch]
        )
        config.monitor.targets = [target]
        let expectedURL = URL(string: "https://g.test/group/app/-/pipelines/1")
        var requestedBranches: [String] = []
        let store = PipelineMonitorStore(fetcher: { inst, token, received in
            XCTAssertEqual(inst.id, instanceId)
            XCTAssertEqual(token, "tk")
            XCTAssertEqual(received.target, target)
            requestedBranches.append(received.branch)
            return PipelineResult(status: .success, webURL: expectedURL, updatedAt: nil)
        })

        await store.refreshAll(config: config) { id in
            id == instanceId ? "tk" : nil
        }

        XCTAssertEqual(requestedBranches, ["main", "release"])
        XCTAssertEqual(store.statuses[target.statusId(for: mainWatch)]?.status, .success)
        XCTAssertEqual(store.statuses[target.statusId(for: releaseWatch)]?.webURL, expectedURL)
    }

    func testRefreshAllResolvesRuleAndRegexWatchesToLatestMatchingBranch() async {
        let instanceId = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        var config = AppConfig.defaultEmpty
        config.instances = [makeInstance(id: instanceId)]
        let ruleWatch = MonitorBranchWatch(
            id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
            selector: .rule(prefix: "test", separator: "-", format: .yyyymmdd)
        )
        let regexWatch = MonitorBranchWatch(
            id: UUID(uuidString: "33333333-3333-3333-3333-333333333333")!,
            selector: .regex("^release-\\d{8}$")
        )
        let target = MonitorTarget(
            instanceId: instanceId,
            projectId: 42,
            name: "app",
            pathWithNamespace: "group/app",
            watches: [ruleWatch, regexWatch]
        )
        config.monitor.targets = [target]
        var requestedBranches: [String] = []
        let store = PipelineMonitorStore(
            fetcher: { _, _, request in
                requestedBranches.append(request.branch)
                return PipelineResult(status: .success, webURL: nil, updatedAt: nil)
            },
            branchProvider: { _, _, _, search in
                if search == "^test-" {
                    return [
                        GLBranch(name: "test-20260520"),
                        GLBranch(name: "test-20260525")
                    ]
                }
                return [
                    GLBranch(name: "release-20260519"),
                    GLBranch(name: "release-20260525"),
                    GLBranch(name: "feature-abc")
                ]
            }
        )

        await store.refreshAll(config: config) { _ in "tk" }

        XCTAssertEqual(requestedBranches, ["test-20260525", "release-20260525"])
        XCTAssertEqual(store.statuses[target.statusId(for: ruleWatch)]?.resolvedBranch, "test-20260525")
        XCTAssertEqual(store.statuses[target.statusId(for: regexWatch)]?.resolvedBranch, "release-20260525")
    }

    func testRefreshAllUsesCISelectorWhenBusinessBranchDiffersFromPipelineBranch() async {
        let instanceId = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        var config = AppConfig.defaultEmpty
        config.instances = [makeInstance(id: instanceId)]
        let watch = MonitorBranchWatch(
            id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
            selector: .fixed("master"),
            ciSelector: .rule(prefix: "release", separator: "-", format: .yyyymmddWithTail),
            role: .production
        )
        let target = MonitorTarget(
            instanceId: instanceId,
            projectId: 42,
            name: "app",
            pathWithNamespace: "group/app",
            watches: [watch]
        )
        config.monitor.targets = [target]
        var requestedBranches: [String] = []
        let store = PipelineMonitorStore(
            fetcher: { _, _, request in
                requestedBranches.append(request.branch)
                return PipelineResult(status: .success, webURL: nil, updatedAt: nil)
            },
            branchProvider: { _, _, _, search in
                XCTAssertEqual(search, "^release-")
                return [
                    GLBranch(name: "release-20260526-04"),
                    GLBranch(name: "release-20260526-07"),
                    GLBranch(name: "master")
                ]
            }
        )

        await store.refreshAll(config: config) { _ in "tk" }

        XCTAssertEqual(requestedBranches, ["release-20260526-07"])
        XCTAssertEqual(store.statuses[target.statusId(for: watch)]?.resolvedBranch, "release-20260526-07")
    }

    func testRefreshAllDisplaysActualPipelineRefWhenFetcherSelectsRunningProductionRelease() async {
        let instanceId = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        var config = AppConfig.defaultEmpty
        config.instances = [makeInstance(id: instanceId)]
        let watch = MonitorBranchWatch(
            id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
            selector: .fixed("master"),
            ciSelector: .rule(prefix: "release", separator: "-", format: .yyyymmddWithTail),
            role: .production
        )
        let target = MonitorTarget(
            instanceId: instanceId,
            projectId: 42,
            name: "app",
            pathWithNamespace: "group/app",
            watches: [watch]
        )
        config.monitor.targets = [target]
        let store = PipelineMonitorStore(
            fetcher: { _, _, request in
                XCTAssertEqual(request.branch, "release-20260527-09")
                return PipelineResult(
                    status: .running,
                    webURL: URL(string: "https://g.test/group/app/-/pipelines/10"),
                    updatedAt: nil,
                    startedAt: Date(timeIntervalSince1970: 100),
                    ref: "release-20260527-08"
                )
            },
            branchProvider: { _, _, _, search in
                XCTAssertEqual(search, "^release-")
                return [
                    GLBranch(name: "release-20260527-08"),
                    GLBranch(name: "release-20260527-09")
                ]
            },
            durationProvider: { _, _, _, branch in
                XCTAssertEqual(branch, "release-20260527-08")
                return [60, 90]
            }
        )

        await store.refreshAll(config: config) { _ in "tk" }

        let status = store.statuses[target.statusId(for: watch)]
        XCTAssertEqual(status?.status, .running)
        XCTAssertEqual(status?.resolvedBranch, "release-20260527-08")
    }

    func testRefreshAllStoresErrorWhenDynamicWatchDoesNotMatchBranch() async {
        let instanceId = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        var config = AppConfig.defaultEmpty
        config.instances = [makeInstance(id: instanceId)]
        let watch = MonitorBranchWatch(selector: .regex("^release-\\d{8}$"))
        let target = MonitorTarget(
            instanceId: instanceId,
            projectId: 42,
            name: "app",
            pathWithNamespace: "group/app",
            watches: [watch]
        )
        config.monitor.targets = [target]
        let store = PipelineMonitorStore(
            fetcher: { _, _, _ in
                XCTFail("fetcher should not run when no branch matches")
                return PipelineResult(status: .unknown, webURL: nil, updatedAt: nil)
            },
            branchProvider: { _, _, _, _ in [GLBranch(name: "feature-abc")] }
        )

        await store.refreshAll(config: config) { _ in "tk" }

        XCTAssertEqual(store.statuses[target.statusId(for: watch)]?.status, .unknown)
        XCTAssertEqual(store.statuses[target.statusId(for: watch)]?.errorMessage, "未匹配到分支")
    }

    func testRefreshAllStoresRunningBaselineDuration() async {
        let instanceId = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        var config = AppConfig.defaultEmpty
        config.instances = [makeInstance(id: instanceId)]
        let watch = MonitorBranchWatch(selector: .fixed("main"))
        let target = MonitorTarget(
            instanceId: instanceId,
            projectId: 42,
            name: "app",
            pathWithNamespace: "group/app",
            watches: [watch]
        )
        config.monitor.targets = [target]
        var durationBranches: [String] = []
        let store = PipelineMonitorStore(
            fetcher: { _, _, request in
                PipelineResult(
                    status: .running,
                    webURL: nil,
                    updatedAt: nil,
                    startedAt: Date(timeIntervalSince1970: 100)
                )
            },
            durationProvider: { _, _, _, branch in
                durationBranches.append(branch)
                return [20, 40]
            }
        )

        await store.refreshAll(config: config) { _ in "tk" }

        XCTAssertEqual(durationBranches, ["main"])
        XCTAssertEqual(store.statuses[target.statusId(for: watch)]?.baselineDuration, 30)
        XCTAssertEqual(store.statuses[target.statusId(for: watch)]?.startedAt, Date(timeIntervalSince1970: 100))
    }

    func testRefreshAllStoresErrorWhenTokenIsMissing() async {
        let instanceId = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        var config = AppConfig.defaultEmpty
        config.instances = [makeInstance(id: instanceId)]
        let watch = MonitorBranchWatch(selector: .fixed("main"))
        let target = MonitorTarget(
            instanceId: instanceId,
            projectId: 42,
            name: "app",
            pathWithNamespace: "group/app",
            watches: [watch]
        )
        config.monitor.targets = [target]
        let store = PipelineMonitorStore(fetcher: { _, _, _ in
            XCTFail("fetcher should not run without token")
            return PipelineResult(status: .unknown, webURL: nil, updatedAt: nil)
        })

        await store.refreshAll(config: config) { _ in nil }

        XCTAssertEqual(store.statuses[target.statusId(for: watch)]?.status, .unknown)
        XCTAssertEqual(store.statuses[target.statusId(for: watch)]?.errorMessage, "缺少 PAT")
    }

    private func makeInstance(id: UUID) -> GitLabInstance {
        GitLabInstance(
            id: id,
            name: "gitlab",
            baseURL: URL(string: "https://g.test")!,
            defaultCloneRoot: URL(fileURLWithPath: "/tmp"),
            cloneProtocol: .https
        )
    }
}

import XCTest
@testable import GitLabMenu

final class MainDashboardCopyTests: XCTestCase {
    func testDashboardExposesCoreWorkflowLabels() {
        XCTAssertEqual(MainDashboardCopy.configureGitLabTitle, "配置 GitLab")
        XCTAssertEqual(MainDashboardCopy.projectsTitle, "拉取项目并同步")
        XCTAssertEqual(MainDashboardCopy.emptyProjectHint, "先配置 GitLab 基本信息和 PAT，然后刷新项目列表。")
    }
}

import SwiftUI

struct MainDashboardWindow: View {
    @Environment(SettingsStore.self) private var settings
    @State private var selectedTab: DashboardTab = .configure

    enum DashboardTab: Hashable {
        case configure
        case projects
        case clone
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            TabView(selection: $selectedTab) {
                SettingsScene()
                    .tabItem { Label(MainDashboardCopy.configureGitLabTitle, systemImage: "server.rack") }
                    .tag(DashboardTab.configure)

                ProjectListWindow()
                    .tabItem { Label(MainDashboardCopy.projectsTitle, systemImage: "tray.and.arrow.down") }
                    .tag(DashboardTab.projects)

                CloneTab()
                    .tabItem { Label("克隆设置", systemImage: "gearshape.2") }
                    .tag(DashboardTab.clone)
                    .padding(12)
            }
        }
        .frame(minWidth: 920, minHeight: 640)
        .onAppear {
            selectedTab = settings.config.instances.isEmpty ? .configure : .projects
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "network")
                .font(.title2)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("GitLabMenu")
                    .font(.headline)
                Text("配置 GitLab 基本信息，拉取项目列表，然后批量 clone / pull 到本地。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let instance = currentInstance {
                Label(instance.name, systemImage: "checkmark.circle")
                    .foregroundStyle(.green)
            } else {
                Label("未配置 GitLab", systemImage: "exclamationmark.circle")
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var currentInstance: GitLabInstance? {
        if let id = settings.currentInstanceId,
           let inst = settings.config.instances.first(where: { $0.id == id }) {
            return inst
        }
        return settings.config.instances.first
    }
}

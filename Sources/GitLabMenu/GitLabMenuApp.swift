import SwiftUI

@main
struct GitLabMenuApp: App {
    @NSApplicationDelegateAdaptor(AppLifecycleDelegate.self) private var appDelegate
    @State private var settings: SettingsStore
    @State private var projects = ProjectStore()
    @State private var cloneJobs = CloneJobStore()
    @State private var pipelineMonitor = PipelineMonitorStore()
    @State private var fatalLoadError: String?

    init() {
        do {
            try AppPaths.ensureSupportDirectoryExists()
            if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
                let testConfig = FileManager.default.temporaryDirectory
                    .appendingPathComponent("glm-xctest-\(UUID().uuidString).json")
                _settings = State(initialValue: try SettingsStore(
                    configFile: ConfigFile(url: testConfig),
                    keychain: KeychainHelper(service: "GitLabMenuTests-\(UUID().uuidString)")
                ))
            } else {
                _settings = State(initialValue: try SettingsStore())
            }
            _fatalLoadError = State(initialValue: nil)
        } catch {
            let stub = try! SettingsStore(
                configFile: ConfigFile(url: FileManager.default.temporaryDirectory
                    .appendingPathComponent("glm-fallback.json")),
                keychain: KeychainHelper(service: "GitLabMenu")
            )
            _settings = State(initialValue: stub)
            _fatalLoadError = State(initialValue: error.localizedDescription)
        }
    }

    var body: some Scene {
        WindowGroup("GitLabMenu", id: "main") {
            MainDashboardWindow()
                .environment(settings)
                .environment(projects)
                .environment(cloneJobs)
                .environment(pipelineMonitor)
        }

        MenuBarExtra("GitLabMenu", systemImage: "network") {
            MenuBarPopover(fatalLoadError: fatalLoadError)
                .environment(settings)
                .environment(projects)
                .environment(cloneJobs)
                .environment(pipelineMonitor)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsScene()
                .environment(settings)
                .frame(minWidth: 560, minHeight: 360)
        }

        Window("项目列表", id: "project-list") {
            ProjectListWindow()
                .environment(settings)
                .environment(projects)
                .environment(cloneJobs)
                .environment(pipelineMonitor)
        }
        .windowResizability(.contentSize)
    }
}

import SwiftUI

struct MenuBarPopover: View {
    let fatalLoadError: String?
    @Environment(SettingsStore.self) private var settings
    @Environment(ProjectStore.self) private var projects
    @Environment(CloneJobStore.self) private var jobs
    @Environment(\.openWindow) private var openWindow
    @State private var defaultMode: CloneMode = .pull
    @State private var statusMessage: String?

    private var currentInstance: GitLabInstance? {
        if let id = settings.currentInstanceId,
           let inst = settings.config.instances.first(where: { $0.id == id }) {
            return inst
        }
        return settings.config.instances.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let fatalLoadError {
                Text("配置加载失败: \(fatalLoadError)")
                    .foregroundStyle(.red).font(.caption)
            }

            HStack {
                Text("GitLabMenu").font(.headline)
                Spacer()
                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                } label: {
                    Image(systemName: "macwindow")
                }
                .buttonStyle(.plain)
                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                } label: {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.plain)
            }

            if settings.config.instances.isEmpty {
                Text(MainDashboardCopy.emptyProjectHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                } label: {
                    HStack {
                        Image(systemName: "server.rack")
                        Text(MainDashboardCopy.configureGitLabTitle)
                    }
                    .frame(maxWidth: .infinity)
                }
            }

            if !settings.config.instances.isEmpty {
                Picker("实例", selection: Binding(
                    get: { settings.currentInstanceId ?? currentInstance?.id ?? UUID() },
                    set: { settings.currentInstanceId = $0 }
                )) {
                    ForEach(settings.config.instances) { inst in
                        Text(inst.name).tag(inst.id)
                    }
                }
                .labelsHidden()
            }

            Divider()

            Picker("默认模式", selection: $defaultMode) {
                ForEach(CloneMode.allCases) { m in
                    Text(m.displayName).tag(m)
                }
            }
            .pickerStyle(.segmented)

            Button {
                Task { await triggerSyncAll() }
            } label: {
                HStack {
                    Image(systemName: "play.fill")
                    Text("一键同步全部")
                }
                .frame(maxWidth: .infinity)
            }
            .disabled(currentInstance == nil || jobs.isRunning)

            Button {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "project-list")
            } label: {
                HStack {
                    Image(systemName: "list.bullet.rectangle")
                    Text("打开项目列表…")
                }
                .frame(maxWidth: .infinity)
            }

            Button {
                openCloneRoot()
            } label: {
                HStack {
                    Image(systemName: "folder")
                    Text("打开克隆目录")
                }
                .frame(maxWidth: .infinity)
            }
            .disabled(currentInstance == nil)

            if jobs.isRunning, let job = jobs.currentJob {
                Divider()
                let total = job.projects.count
                let done = jobs.summary.success + jobs.summary.failed + jobs.summary.skipped
                Text("同步中 \(done)/\(total)")
                    .font(.caption)
                ProgressView(value: Double(done), total: Double(max(total, 1)))
            } else if let s = statusMessage {
                Text(s).font(.caption).foregroundStyle(.secondary)
            }

            Divider()
            Button("退出 GitLabMenu") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .padding(10)
        .frame(width: 300)
        .onAppear { defaultMode = settings.config.clone.defaultMode }
    }

    @MainActor
    private func triggerSyncAll() async {
        guard let inst = currentInstance else { return }
        if defaultMode == .reclone {
            // Popover 内不便弹模态,提示用户走列表窗
            statusMessage = "强制重新克隆请到项目列表窗口确认后执行"
            return
        }
        let coord = BulkSyncCoordinator(
            settings: settings, projects: projects, jobs: jobs
        )
        let ok = await coord.sync(in: inst, mode: defaultMode)
        if !ok {
            statusMessage = "该实例下没有可同步的项目(可能未配置或拉取失败)"
        } else {
            statusMessage = nil
        }
    }

    private func openCloneRoot() {
        guard let inst = currentInstance else { return }
        try? FileManager.default.createDirectory(
            at: inst.defaultCloneRoot, withIntermediateDirectories: true
        )
        NSWorkspace.shared.activateFileViewerSelecting([inst.defaultCloneRoot])
    }
}

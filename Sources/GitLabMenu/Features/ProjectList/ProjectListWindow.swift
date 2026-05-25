import SwiftUI

struct ProjectListWindow: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(ProjectStore.self) private var store
    @Environment(CloneJobStore.self) private var jobs
    @State private var vm = ProjectListViewModel()
    @State private var currentInstanceId: UUID?
    @State private var showProgress: Bool = false
    @State private var pendingReclone: Bool = false

    var currentInstance: GitLabInstance? {
        guard let id = currentInstanceId
                ?? settings.currentInstanceId
                ?? settings.config.instances.first?.id
        else { return nil }
        return settings.config.instances.first(where: { $0.id == id })
    }

    var projects: [GLProject] {
        guard let id = currentInstance?.id else { return [] }
        return store.projects(for: id)
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            list
                .overlay {
                    if settings.config.instances.isEmpty {
                        ContentUnavailableView(
                            MainDashboardCopy.configureGitLabTitle,
                            systemImage: "server.rack",
                            description: Text(MainDashboardCopy.emptyProjectHint)
                        )
                    } else if let inst = currentInstance,
                              let error = store.lastError[inst.id],
                              !error.isEmpty {
                        ContentUnavailableView(
                            "项目列表加载失败",
                            systemImage: "exclamationmark.triangle",
                            description: Text(error)
                        )
                    } else if let inst = currentInstance,
                              store.loading[inst.id] != true,
                              projects.isEmpty {
                        ContentUnavailableView(
                            "还没有项目列表",
                            systemImage: "tray.and.arrow.down",
                            description: Text("点击“刷新列表”从当前 GitLab 实例拉取项目。")
                        )
                    }
                }
            Divider()
            footer
        }
        .frame(minWidth: 720, minHeight: 480)
        .onAppear { reloadIfNeeded() }
        .onChange(of: currentInstanceId) { _, _ in reloadIfNeeded() }
        .sheet(isPresented: $showProgress) {
            CloneProgressSheet()
                .environment(jobs)
        }
        .alert("确定要强制重新克隆吗?",
               isPresented: $pendingReclone,
               actions: {
                   Button("取消", role: .cancel) {}
                   Button("继续删除并重新克隆", role: .destructive) { runJob() }
               },
               message: {
                   let count = vm.selectedIds.count
                   Text("将删除 \(count) 个本地目录(若存在)后重新 clone。此操作不可恢复。")
               })
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Text("项目列表").font(.headline)
            Picker("实例", selection: Binding(
                get: { currentInstance?.id ?? UUID() },
                set: { currentInstanceId = $0 }
            )) {
                ForEach(settings.config.instances) { inst in
                    Text(inst.name).tag(inst.id)
                }
            }
            .labelsHidden()
            .frame(width: 180)

            TextField("搜索…", text: $vm.searchText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 200)
            Spacer()
            if let id = currentInstance?.id, store.loading[id] == true {
                ProgressView().controlSize(.small)
            }
            Button("⟳ 刷新列表") { Task { await reload() } }
                .disabled(currentInstance == nil)
        }
        .padding(8)
    }

    private var list: some View {
        let visible = vm.displayed(all: projects)
        return List {
            HStack {
                let allSelected = !visible.isEmpty &&
                    Set(visible.map(\.id)).isSubset(of: vm.selectedIds)
                Toggle(isOn: Binding(
                    get: { allSelected },
                    set: { _ in vm.toggleAll(in: visible) }
                )) {
                    Text("☑ 全选")
                }
                .toggleStyle(.checkbox)
                Text("已选 \(vm.selectedIds.count) / 共 \(visible.count)")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                Spacer()
            }

            ForEach(visible) { project in
                HStack {
                    Toggle(isOn: Binding(
                        get: { vm.selectedIds.contains(project.id) },
                        set: { isOn in
                            if isOn { vm.selectedIds.insert(project.id) }
                            else { vm.selectedIds.remove(project.id) }
                        }
                    )) { EmptyView() }
                    .toggleStyle(.checkbox)
                    VStack(alignment: .leading) {
                        Text(project.pathWithNamespace).font(.body)
                        Text(project.webURL.absoluteString)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let inst = currentInstance,
                       LocalRepoChecker.isCloned(
                            rootDirectory: inst.defaultCloneRoot,
                            pathWithNamespace: project.pathWithNamespace) {
                        Text("✅ 已克隆").foregroundStyle(.green).font(.caption)
                    } else {
                        Text("⚠ 未克隆").foregroundStyle(.orange).font(.caption)
                    }
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Picker("模式", selection: $vm.mode) {
                ForEach(CloneMode.allCases) { m in
                    Text(m.displayName).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 360)
            Spacer()
            Button("对选中项执行同步 →") {
                triggerSync()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(vm.selectedIds.isEmpty || jobs.isRunning || currentInstance == nil)
        }
        .padding(8)
    }

    // MARK: - Helpers

    private func reloadIfNeeded() {
        guard let inst = currentInstance,
              store.projects[inst.id] == nil else { return }
        Task { await reload() }
    }

    @MainActor
    private func reload() async {
        guard let inst = currentInstance,
              let token = settings.token(for: inst.id)
        else { return }
        await store.reload(instance: inst, token: token)
    }

    // MARK: - Sync

    private func triggerSync() {
        guard let inst = currentInstance,
              settings.token(for: inst.id) != nil else { return }
        let chosen = projects.filter { vm.selectedIds.contains($0.id) }
        guard !chosen.isEmpty else { return }
        if vm.mode == .reclone {
            pendingReclone = true
        } else {
            runJob()
        }
    }

    private func runJob() {
        guard let inst = currentInstance else { return }
        let chosen = projects.filter { vm.selectedIds.contains($0.id) }
        guard !chosen.isEmpty else { return }
        showProgress = true
        let coord = BulkSyncCoordinator(
            settings: settings, projects: store, jobs: jobs
        )
        Task { await coord.sync(in: inst, mode: vm.mode, projectsToSync: chosen) }
    }
}

import SwiftUI

struct ProjectListWindow: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(ProjectStore.self) private var store
    @Environment(CloneJobStore.self) private var jobs
    @State private var vm = ProjectListViewModel()
    @State private var currentInstanceId: UUID?
    @State private var showProgress: Bool = false
    @State private var pendingReclone: Bool = false
    @State private var pendingBranchSwitch: Bool = false
    @State private var pendingDiscardBranchSwitch: Bool = false
    @State private var pendingMonitorProject: GLProject?
    @State private var monitorWatchesDraft: [MonitorBranchWatch] = []
    @State private var branchSwitchTarget: String = ""
    @State private var branchSwitchBaseDrafts: [Int: String] = [:]
    @State private var branchSwitchDirtyPolicy: DirtyWorktreePolicy = .skip
    @State private var monitorMessage: String?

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

    private var selectedProjects: [GLProject] {
        projects.filter { vm.selectedIds.contains($0.id) }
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
        .sheet(isPresented: $pendingBranchSwitch) {
            BranchSwitchSheet(
                projects: selectedProjects,
                targetBranch: $branchSwitchTarget,
                baseBranches: $branchSwitchBaseDrafts,
                dirtyPolicy: $branchSwitchDirtyPolicy,
                onCancel: { pendingBranchSwitch = false },
                onRun: { triggerBranchSwitchFromSheet() }
            )
        }
        .sheet(item: $pendingMonitorProject) { project in
            MonitorBranchSheet(
                project: project,
                watches: $monitorWatchesDraft,
                onCancel: { pendingMonitorProject = nil },
                onSave: { saveMonitor(project) }
            )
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
        .alert("确定丢弃所有未提交改动并继续吗?",
               isPresented: $pendingDiscardBranchSwitch,
               actions: {
                   Button("取消", role: .cancel) {}
                   Button("丢弃并继续", role: .destructive) { runBranchSwitch() }
               },
               message: {
                   Text("会对存在未提交改动的仓库执行 git reset --hard 和 git clean -fd，未提交改动不可恢复。")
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
                    monitorControl(for: project)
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
            if let monitorMessage {
                Text(monitorMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button("批量切分支…") {
                configureBranchSwitch()
            }
            .disabled(vm.selectedIds.isEmpty || jobs.isRunning || currentInstance == nil)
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

    private func monitorControl(for project: GLProject) -> some View {
        let target = monitorTarget(for: project)
        return HStack(spacing: 6) {
            if let target {
                Text(target.roleSummary.isEmpty ? target.normalizedBranches.joined(separator: ", ") : target.roleSummary)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(2)
                    .fixedSize(horizontal: true, vertical: true)
            }
            Button {
                configureMonitor(project)
            } label: {
                Label(target == nil ? "观测" : "更新观测", systemImage: "eye")
            }
            .buttonStyle(.borderless)
        }
    }

    private func monitorTarget(for project: GLProject) -> MonitorTarget? {
        let targetId = "\(project.instanceId.uuidString):\(project.id)"
        return settings.config.monitor.targets.first { $0.id == targetId }
    }

    private func defaultBaseBranch(for project: GLProject) -> String {
        if let selector = monitorTarget(for: project)?.productionWatch?.selector,
           case .fixed(let branch) = selector {
            let trimmed = branch.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return project.defaultBranch ?? "main"
    }

    private func configureMonitor(_ project: GLProject) {
        if let existing = monitorTarget(for: project)?.watches {
            monitorWatchesDraft = sortedMonitorWatches(existing)
        } else {
            monitorWatchesDraft = [
                MonitorBranchWatch(
                    selector: .fixed(project.defaultBranch ?? "main"),
                    role: .production
                )
            ]
        }
        pendingMonitorProject = project
    }

    private func saveMonitor(_ project: GLProject) {
        let watches = sanitizedMonitorWatches(monitorWatchesDraft)
        do {
            if watches.isEmpty {
                if let target = monitorTarget(for: project) {
                    try settings.removeMonitorTarget(id: target.id)
                }
                monitorMessage = "已关闭 \(project.pathWithNamespace) 的 CI/CD 观测"
            } else {
                try settings.upsertMonitorTarget(project: project, watches: watches)
                let label = watches
                    .map { "\($0.role.displayName): \($0.selector.displayHint)" }
                    .joined(separator: ", ")
                monitorMessage = "已观测 \(project.pathWithNamespace) @ \(label)"
            }
            pendingMonitorProject = nil
        } catch {
            monitorMessage = error.localizedDescription
        }
    }

    private func sanitizedMonitorWatches(_ source: [MonitorBranchWatch]) -> [MonitorBranchWatch] {
        sortedMonitorWatches(source).filter { !$0.selector.displayHint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private func sortedMonitorWatches(_ source: [MonitorBranchWatch]) -> [MonitorBranchWatch] {
        let roleOrder: [MonitorBranchRole: Int] = [
            .production: 0,
            .testing: 1,
            .custom: 2
        ]
        return source.sorted {
            (roleOrder[$0.role] ?? 9, $0.id.uuidString) <
                (roleOrder[$1.role] ?? 9, $1.id.uuidString)
        }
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
        let chosen = selectedProjects
        guard !chosen.isEmpty else { return }
        if vm.mode == .reclone {
            pendingReclone = true
        } else {
            runJob()
        }
    }

    private func runJob() {
        guard let inst = currentInstance else { return }
        let chosen = selectedProjects
        guard !chosen.isEmpty else { return }
        showProgress = true
        let coord = BulkSyncCoordinator(
            settings: settings, projects: store, jobs: jobs
        )
        Task { await coord.sync(in: inst, mode: vm.mode, projectsToSync: chosen) }
    }

    // MARK: - Branch switch

    private func configureBranchSwitch() {
        let chosen = selectedProjects
        guard !chosen.isEmpty else { return }
        branchSwitchBaseDrafts = Dictionary(uniqueKeysWithValues:
            chosen.map { ($0.id, defaultBaseBranch(for: $0)) }
        )
        if branchSwitchTarget.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            branchSwitchTarget = "feature/"
        }
        branchSwitchDirtyPolicy = .skip
        pendingBranchSwitch = true
    }

    private func triggerBranchSwitchFromSheet() {
        if branchSwitchDirtyPolicy == .discard {
            pendingDiscardBranchSwitch = true
        } else {
            runBranchSwitch()
        }
    }

    private func runBranchSwitch() {
        guard let inst = currentInstance else { return }
        let chosen = selectedProjects
        guard !chosen.isEmpty else { return }
        pendingBranchSwitch = false
        showProgress = true
        let coord = BulkBranchSwitchCoordinator(settings: settings, jobs: jobs)
        Task {
            await coord.switchBranches(
                in: inst,
                projectsToSwitch: chosen,
                targetBranch: branchSwitchTarget,
                baseBranches: branchSwitchBaseDrafts,
                dirtyPolicy: branchSwitchDirtyPolicy
            )
        }
    }
}

private struct BranchSwitchSheet: View {
    let projects: [GLProject]
    @Binding var targetBranch: String
    @Binding var baseBranches: [Int: String]
    @Binding var dirtyPolicy: DirtyWorktreePolicy
    let onCancel: () -> Void
    let onRun: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("批量切分支")
                .font(.headline)

            Form {
                TextField("目标分支", text: $targetBranch)
                    .textFieldStyle(.roundedBorder)

                Picker("未提交改动", selection: $dirtyPolicy) {
                    ForEach(DirtyWorktreePolicy.allCases) { policy in
                        Text(policy.displayName).tag(policy)
                    }
                }

                Text(dirtyPolicy.warningText)
                    .font(.caption)
                    .foregroundStyle(dirtyPolicy == .discard ? .red : .secondary)
            }
            .frame(height: 112)

            Text("基准分支")
                .font(.subheadline.weight(.semibold))

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(projects) { project in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(project.pathWithNamespace)
                                    .font(.body)
                                    .lineLimit(1)
                                Text("将从 origin/\(baseBranches[project.id] ?? project.defaultBranch ?? "main") 新建目标分支")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            TextField("基准分支", text: Binding(
                                get: { baseBranches[project.id] ?? project.defaultBranch ?? "main" },
                                set: { baseBranches[project.id] = $0 }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 180)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .frame(minHeight: 180)

            HStack {
                Text("已选 \(projects.count) 个项目")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("取消") { onCancel() }
                Button("开始切分支") { onRun() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(targetBranch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 640)
        .frame(minHeight: 420)
    }
}

private struct MonitorBranchSheet: View {
    let project: GLProject
    @Binding var watches: [MonitorBranchWatch]
    let onCancel: () -> Void
    let onSave: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("配置观测分支")
                .font(.headline)

            VStack(alignment: .leading, spacing: 4) {
                Text(project.pathWithNamespace)
                    .font(.body)
                Text(project.webURL.absoluteString)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            VStack(alignment: .leading, spacing: 8) {
                BranchRoleEditor(
                    title: MonitorBranchRole.production.displayName,
                    isEnabled: enabledBinding(
                        role: .production,
                        fallback: .fixed(project.defaultBranch ?? "main")
                    ),
                    selector: selectorBinding(
                        role: .production,
                        fallback: .fixed(project.defaultBranch ?? "main")
                    ),
                    ciSelector: ciSelectorBinding(
                        role: .production,
                        fallback: .rule(prefix: "release", separator: "-", format: .yyyymmddWithTail)
                    ),
                    ciSelectorEnabled: ciSelectorEnabledBinding(
                        role: .production,
                        fallback: .rule(prefix: "release", separator: "-", format: .yyyymmddWithTail)
                    )
                )

                BranchRoleEditor(
                    title: MonitorBranchRole.testing.displayName,
                    isEnabled: enabledBinding(
                        role: .testing,
                        fallback: .rule(prefix: "test", separator: "", format: .yyyymmdd)
                    ),
                    selector: selectorBinding(
                        role: .testing,
                        fallback: .rule(prefix: "test", separator: "", format: .yyyymmdd)
                    ),
                    ciSelector: ciSelectorBinding(
                        role: .testing,
                        fallback: .rule(prefix: "test", separator: "", format: .yyyymmdd)
                    ),
                    ciSelectorEnabled: ciSelectorEnabledBinding(
                        role: .testing,
                        fallback: .rule(prefix: "test", separator: "", format: .yyyymmdd)
                    )
                )

                ForEach($watches) { $watch in
                    if watch.role == .custom {
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(MonitorBranchRole.custom.displayName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                BranchSelectorEditor(selector: $watch.selector)
                            }

                            Button {
                                watches.removeAll { $0.id == watch.id }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Button {
                    watches.append(MonitorBranchWatch(selector: .fixed(project.defaultBranch ?? "main"), role: .custom))
                } label: {
                    Label("添加其他观测分支", systemImage: "plus.circle")
                }
            }

            HStack {
                Spacer()
                Button("取消") {
                    onCancel()
                }
                Button("保存观测") {
                    onSave()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 520)
    }

    private func enabledBinding(role: MonitorBranchRole, fallback: BranchSelector) -> Binding<Bool> {
        Binding(
            get: {
                watches.contains { $0.role == role }
            },
            set: { isEnabled in
                if isEnabled {
                    if !watches.contains(where: { $0.role == role }) {
                        watches.append(MonitorBranchWatch(selector: fallback, role: role))
                    }
                } else {
                    watches.removeAll { $0.role == role }
                }
            }
        )
    }

    private func selectorBinding(role: MonitorBranchRole, fallback: BranchSelector) -> Binding<BranchSelector> {
        Binding(
            get: {
                watches.first(where: { $0.role == role })?.selector ?? fallback
            },
            set: { newSelector in
                if let index = watches.firstIndex(where: { $0.role == role }) {
                    watches[index].selector = newSelector
                } else {
                    watches.append(MonitorBranchWatch(selector: newSelector, role: role))
                }
            }
        )
    }

    private func ciSelectorBinding(role: MonitorBranchRole, fallback: BranchSelector) -> Binding<BranchSelector> {
        Binding(
            get: {
                watches.first(where: { $0.role == role })?.ciSelector ?? fallback
            },
            set: { newSelector in
                if let index = watches.firstIndex(where: { $0.role == role }) {
                    watches[index].ciSelector = newSelector
                }
            }
        )
    }

    private func ciSelectorEnabledBinding(role: MonitorBranchRole, fallback: BranchSelector) -> Binding<Bool> {
        Binding(
            get: {
                watches.first(where: { $0.role == role })?.ciSelector != nil
            },
            set: { isEnabled in
                if let index = watches.firstIndex(where: { $0.role == role }) {
                    watches[index].ciSelector = isEnabled ? fallback : nil
                }
            }
        )
    }
}

private struct BranchRoleEditor: View {
    let title: String
    @Binding var isEnabled: Bool
    @Binding var selector: BranchSelector
    @Binding var ciSelector: BranchSelector
    @Binding var ciSelectorEnabled: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(title, isOn: $isEnabled)
                .toggleStyle(.checkbox)
                .font(.caption)
            if isEnabled {
                BranchSelectorEditor(selector: $selector)
                Toggle("CI/CD 使用其他分支或规则", isOn: $ciSelectorEnabled)
                    .toggleStyle(.checkbox)
                    .font(.caption2)
                if ciSelectorEnabled {
                    BranchSelectorEditor(selector: $ciSelector)
                }
            }
        }
    }
}

struct BranchSelectorEditor: View {
    @Binding var selector: BranchSelector

    private enum Mode: String, CaseIterable, Identifiable {
        case fixed = "固定分支"
        case rule = "动态匹配最新"
        case regex = "自定义正则"
        var id: String { rawValue }
    }

    @State private var mode: Mode = .fixed
    @State private var fixedBranch = "main"
    @State private var rulePrefix = "test"
    @State private var ruleSeparator = ""
    @State private var ruleFormat: BranchDateFormat = .yyyymmdd
    @State private var regexPattern = "^test-\\d{8}$"

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Picker("类型", selection: $mode) {
                ForEach(Mode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch mode {
            case .fixed:
                TextField("分支名", text: $fixedBranch)
                    .textFieldStyle(.roundedBorder)
            case .rule:
                HStack {
                    TextField("前缀", text: $rulePrefix)
                        .textFieldStyle(.roundedBorder)
                    TextField("分隔符", text: $ruleSeparator)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 70)
                    Picker("", selection: $ruleFormat) {
                        ForEach(BranchDateFormat.allCases, id: \.self) { format in
                            Text(format.displayName).tag(format)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }
                Text("匹配示例: \(exampleBranch)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            case .regex:
                TextField("^test-\\d{8}$", text: $regexPattern)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.caption, design: .monospaced))
            }
        }
        .onAppear { syncFromSelector() }
        .onChange(of: mode) { _, _ in publish() }
        .onChange(of: fixedBranch) { _, _ in publish() }
        .onChange(of: rulePrefix) { _, _ in publish() }
        .onChange(of: ruleSeparator) { _, _ in publish() }
        .onChange(of: ruleFormat) { _, _ in publish() }
        .onChange(of: regexPattern) { _, _ in publish() }
    }

    private var exampleBranch: String {
        let prefix = rulePrefix.isEmpty ? "test" : rulePrefix
        let head = "\(prefix)\(ruleSeparator)"
        switch ruleFormat {
        case .yyyymmdd: return "\(head)20260525"
        case .yyyymmddDashed: return "\(head)2026-05-25"
        case .yyyymmddDotted: return "\(head)2026.05.25"
        case .yyyymmddWithTail: return "\(head)20260525-hotfix"
        }
    }

    private func syncFromSelector() {
        switch selector {
        case .fixed(let branch):
            mode = .fixed
            fixedBranch = branch
        case .rule(let prefix, let separator, let format):
            mode = .rule
            rulePrefix = prefix
            ruleSeparator = separator
            ruleFormat = format
        case .regex(let pattern):
            mode = .regex
            regexPattern = pattern
        }
    }

    private func publish() {
        switch mode {
        case .fixed:
            selector = .fixed(fixedBranch)
        case .rule:
            selector = .rule(prefix: rulePrefix, separator: ruleSeparator, format: ruleFormat)
        case .regex:
            selector = .regex(regexPattern)
        }
    }
}

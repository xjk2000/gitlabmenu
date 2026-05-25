import SwiftUI

struct CloneProgressSheet: View {
    @Environment(CloneJobStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("同步进度").font(.headline)
                Spacer()
                let s = store.summary
                Text("成功 \(s.success)  失败 \(s.failed)  跳过 \(s.skipped)")
                    .font(.caption).foregroundStyle(.secondary)
            }

            ProgressView(
                value: Double(doneCount()),
                total: Double(max(store.currentJob?.projects.count ?? 1, 1))
            )

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(store.currentJob?.projects ?? []) { p in
                        HStack(alignment: .top) {
                            Text(icon(for: store.progress[p.id]))
                            VStack(alignment: .leading) {
                                Text(p.pathWithNamespace).font(.body)
                                if case .failed(_) = store.progress[p.id],
                                   let err = store.errors[p.id] {
                                    Text(err)
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                        .lineLimit(3)
                                }
                            }
                        }
                    }
                }
            }
            .frame(minHeight: 200)

            HStack {
                Spacer()
                Button(store.isRunning ? "运行中…" : "关闭") {
                    dismiss()
                }
                .disabled(store.isRunning)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(minWidth: 520, minHeight: 360)
    }

    private func doneCount() -> Int {
        store.progress.values.reduce(into: 0) { acc, v in
            switch v {
            case .succeeded, .failed, .skipped: acc += 1
            default: break
            }
        }
    }

    private func icon(for state: CloneItemState?) -> String {
        switch state {
        case .succeeded: return "✅"
        case .failed:    return "❌"
        case .skipped:   return "⏭"
        case .running:   return "⏳"
        case .pending, nil: return "•"
        }
    }
}

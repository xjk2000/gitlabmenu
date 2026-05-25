import SwiftUI

struct AboutTab: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "network")
                .resizable().frame(width: 64, height: 64)
                .foregroundStyle(.tint)
            Text("GitLabMenu").font(.largeTitle)
            Text("版本 \(BuildInfo.version) (\(BuildInfo.commit))")
                .foregroundStyle(.secondary)
            Spacer()
            Link("项目主页", destination: URL(string: "https://github.com")!)
                .font(.caption)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

import Look
import SwiftUI
import UniformTypeIdentifiers
import Words

/// 「排除的应用」：这些应用的窗口不排，它们在前台时快捷键也还给它们。
struct ExcludedTab: View {
    let model: LayoutSettingsModel
    @State private var isPicking = false

    var body: some View {
        CardGroup {
            if model.settings.excluded.isEmpty {
                SettingsRow(.item, tr("排除的应用")) {
                    Button(tr("添加应用"), systemImage: "plus") { isPicking = true }.controlSize(.large).accessibilityIdentifier("windows.exclude.add")
                }
            } else {
                ForEach(model.settings.excluded, id: \.bundleID, content: row)
                Button { isPicking = true } label: {
                    HStack(spacing: 11) {
                        Image(systemName: "plus").font(.system(size: 13)).frame(width: 15)
                        Text(tr("添加应用")).font(.system(size: 13))
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 14).frame(height: 44).contentShape(.rect)
                }.buttonStyle(.plain).accessibilityIdentifier("windows.exclude.add")
            }
        }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.applicationBundle]) {
            if case .success(let url) = $0, let app = model.environment.apps.identity(at: url) { model.update { $0.exclude(app) } }
        }
        .fileDialogDefaultDirectory(.applicationDirectory)
    }
    private func row(_ app: ExcludedApp) -> some View {
        // 以装着的应用为准；卸载了就用当时记下的名称。
        let installed = model.environment.apps.installed(app.bundleID), name = installed?.name ?? app.name
        return HStack(spacing: 10) {
            Image(nsImage: installed?.icon ?? NSWorkspace.shared.icon(for: .applicationBundle)).resizable().frame(width: 26, height: 26).accessibilityHidden(true)
            Text(name).font(.system(size: 13)).lineLimit(1)
            Spacer(minLength: 0)
            Button { model.update { $0.excluded.removeAll { $0.bundleID == app.bundleID } } } label: {
                Image(systemName: "minus").font(.system(size: 13)).frame(width: 30, height: 26).contentShape(.rect)
            }.buttonStyle(.plain).help(tr("移除")).accessibilityLabel(tr("移除「\(name)」")).accessibilityIdentifier("windows.exclude.remove.\(app.bundleID)")
        }.padding(.horizontal, 14).frame(height: 44)
    }
}

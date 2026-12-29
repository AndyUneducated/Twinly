import SwiftUI
import TwinlyCore
import UniformTypeIdentifiers

/// Pick an installed app, name the twin, create it.
struct AddTwinView: View {
    @Environment(TwinlyModel.self) private var model
    @Environment(\.dismissWindow) private var dismissWindow

    @State private var apps: [AppInfo] = []
    @State private var loading = true
    @State private var search = ""
    @State private var selection: AppInfo.ID?
    @State private var name = ""
    @State private var creating = false
    /// Problems are shown in this window; the menu bar panel is usually closed while it is open.
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose an app")
                .font(.title3.weight(.semibold))

            TextField("Search", text: $search)
                .textFieldStyle(.roundedBorder)

            appList

            Button("Other App…", action: chooseOtherApp)
                .buttonStyle(.link)

            Divider()

            details

            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel") { close() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(creating) // closing now would hide a failure message
                Button(creating ? "Creating…" : "Create Twin", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canCreate)
            }
        }
        .padding(20)
        .frame(width: 460, height: 560)
        .onExitCommand { if !creating { close() } } // Escape, even while the search field has focus
        .task { await loadApps() }
        .onChange(of: selection) { _, _ in
            problem = nil
            if let app = selectedApp { name = AppCatalog.suggestedName(for: app, existing: model.twins) }
        }
        .onChange(of: name) { _, _ in problem = nil }
    }

    // MARK: - App list

    private var filteredApps: [AppInfo] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return apps }
        return apps.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private var selectedApp: AppInfo? {
        apps.first { $0.id == selection }
    }

    @ViewBuilder
    private var appList: some View {
        if loading {
            ProgressView("Looking for apps…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(filteredApps, selection: $selection) { app in
                AppListRow(app: app)
                    .tag(app.id)
                    .selectionDisabled(app.strategy == .unsupported)
            }
            .listStyle(.bordered)
            .alternatingRowBackgrounds()
        }
    }

    // MARK: - Details

    @ViewBuilder
    private var details: some View {
        if let app = selectedApp {
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("Name") {
                    TextField("Name", text: $name)
                        .textFieldStyle(.roundedBorder)
                }
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.strategy.title).font(.callout.weight(.medium))
                        Text(app.strategy.explanation)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } icon: {
                    Image(systemName: app.strategy == .bundleClone ? "doc.on.doc" : "folder")
                        .foregroundStyle(.tint)
                }
                if app.strategy == .bundleClone {
                    Text("Some apps don't allow modified copies. Use it at your own risk.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if app.strategy == .dataDirectory {
                    // Browser sign-in links (claude://, cursor://…) go to whichever copy macOS picks.
                    Text("Tip: if signing in opens a browser, quit the original app first so the sign-in comes back to the twin.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            Text("Select an app to see how its twin will be kept separate.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 70, alignment: .topLeading)
        }
    }

    private var canCreate: Bool {
        guard let app = selectedApp, !creating else { return false }
        return app.strategy != .unsupported && !name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    // MARK: - Actions

    private func loadApps() async {
        loading = true
        let excluded = [model.paths.applicationsDirectory]
        apps = await Task.detached(priority: .userInitiated) { AppCatalog.scan(excluding: excluded) }.value
        loading = false
    }

    private func chooseOtherApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(filePath: "/Applications")
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let app = try AppInspector.inspect(url)
            guard !isTwin(app) else {
                problem = "\(app.name) is already a twin. Choose the original app instead."
                return
            }
            if !apps.contains(where: { $0.id == app.id }) { apps.insert(app, at: 0) }
            search = ""
            selection = app.id
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Twinly's own apps: a twin of a twin would only confuse things.
    private func isTwin(_ app: AppInfo) -> Bool {
        let twinsFolder = model.paths.applicationsDirectory.standardizedFileURL.path + "/"
        return app.url.standardizedFileURL.path.hasPrefix(twinsFolder)
            || app.bundleIdentifier.hasPrefix("com.andyuneducated.Twinly")
            || app.bundleIdentifier.contains(".twinly.")
    }

    private func create() {
        guard let app = selectedApp else { return }
        creating = true
        problem = nil
        Task {
            let failure = await model.add(app, name: name)
            creating = false
            if let failure { problem = failure } else { close() }
        }
    }

    private func close() {
        selection = nil
        search = ""
        problem = nil
        dismissWindow(id: WindowID.add)
    }
}

extension AppInfo: @retroactive Identifiable {
    public var id: String { url.path }
}

private struct AppListRow: View {
    let app: AppInfo

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                .resizable()
                .frame(width: 22, height: 22)
            Text(app.name)
            Spacer()
            Text(app.strategy == .unsupported ? "Not supported" : app.strategy.title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .opacity(app.strategy == .unsupported ? 0.45 : 1)
        .padding(.vertical, 2)
    }
}

import SwiftUI
import TwinlyCore

/// One twin in the menu: click to open, "⋯" for everything else.
struct TwinRow: View {
    @Environment(TwinlyModel.self) private var model
    let twin: Twin
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            // The row opens on a tap gesture, which VoiceOver can't see. Only this part is exposed as
            // a button, so "Update" and "⋯" stay separate elements.
            iconAndName
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(twin.name), \(subtitle)")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { Task { await model.open(twin) } }

            Spacer(minLength: 4)

            if model.isBusy(twin) {
                ProgressView().controlSize(.small)
            } else if model.needsRebuild(twin) {
                Button("Update") { Task { await model.rebuild(twin) } }
                    .controlSize(.small)
                    .help("\(sourceName) was updated. Rebuild this copy to match it. Your data is kept.")
            }

            actionsMenu
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(hovering ? Color.primary.opacity(0.07) : .clear, in: .rect(cornerRadius: 6))
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .onTapGesture { Task { await model.open(twin) } }
        .contextMenu { TwinMenuItems(twin: twin) }
        .disabled(model.isBusy(twin))
    }

    private var iconAndName: some View {
        HStack(spacing: 10) {
            Image(nsImage: model.icon(for: twin))
                .resizable()
                .frame(width: 30, height: 30)
                .overlay(alignment: .topTrailing) {
                    if model.isRunning(twin) {
                        Circle()
                            .fill(.green)
                            .frame(width: 8, height: 8)
                            .overlay(Circle().stroke(.background, lineWidth: 1.5))
                            .help("Running")
                    }
                }

            VStack(alignment: .leading, spacing: 1) {
                Text(twin.name).lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(subtitleIsWarning ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
            }
        }
    }

    private var sourceName: String {
        twin.sourceAppURL.deletingPathExtension().lastPathComponent
    }

    private var subtitleIsWarning: Bool {
        model.sourceIsMissing(twin) || model.needsRebuild(twin)
    }

    private var subtitle: String {
        if model.isBusy(twin) { return "Preparing…" }
        if model.sourceIsMissing(twin) { return "\(sourceName) is no longer installed" }
        if model.needsRebuild(twin) { return "\(sourceName) was updated" }
        return model.isRunning(twin) ? "\(sourceName) · Running" : sourceName
    }

    private var actionsMenu: some View {
        Menu {
            TwinMenuItems(twin: twin)
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 18, height: 18)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .opacity(hovering ? 1 : 0.45)
        .id(twin.id)
    }
}

/// The actions for one twin, shared by the "⋯" menu and the right-click menu.
/// A separate view with its own `twin`, so SwiftUI can't mix up the menus of different rows.
private struct TwinMenuItems: View {
    @Environment(TwinlyModel.self) private var model
    let twin: Twin

    var body: some View {
        if model.isRunning(twin) {
            Button("Show") { Task { await model.open(twin) } }
            Button("Quit") { model.quit(twin) }
        } else {
            Button("Open") { Task { await model.open(twin) } }
        }
        if twin.strategy == .dataDirectory {
            Button("Open Original \(twin.sourceAppURL.deletingPathExtension().lastPathComponent)") { Task { await model.openOriginal(of: twin) } }
                .help("Opens \(twin.sourceAppURL.deletingPathExtension().lastPathComponent) itself next to this twin. Use this instead of the Dock icon while the twin is running.")
        }
        Divider()
        Button("Rename…") {
            if let name = Dialogs.askForName(current: twin.name, problem: { model.nameProblem($0, ignoring: twin.id) }) {
                Task { await model.rename(twin, to: name) }
            }
        }
        Button("Show App in Finder") { model.revealApp(twin) }
        Button("Show Data in Finder") { model.revealData(twin) }
        if twin.strategy == .bundleClone {
            Button("Rebuild Copy") { Task { await model.rebuild(twin) } }
        }
        Divider()
        Button("Delete…", role: .destructive) {
            if let removeData = Dialogs.confirmDelete(twin) {
                Task { await model.delete(twin, removeData: removeData) }
            }
        }
    }
}

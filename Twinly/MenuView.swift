import SwiftUI
import TwinlyCore

/// The panel that drops down from the menu bar icon.
struct MenuView: View {
    @Environment(TwinlyModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if model.twins.isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(model.twins) { twin in
                            TwinRow(twin: twin)
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 380)
                .fixedSize(horizontal: false, vertical: true)
            }
            if !model.leftovers.isEmpty {
                LeftoverBanner(count: model.leftovers.count) { model.revealLeftovers() }
            }
            if let message = model.errorMessage {
                ErrorBanner(message: message) { model.errorMessage = nil }
            }
            Divider()
            footer
        }
        .frame(width: 300)
        .onAppear {
            model.refreshRunning()
            model.refreshLoginItem()
            model.refreshLeftovers()
        }
    }

    private var header: some View {
        HStack {
            Text("Twinly").font(.headline)
            Spacer()
            Button(action: showAddWindow) {
                Image(systemName: "plus")
            }
            .buttonStyle(.borderless)
            .help("Add a twin")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "square.on.square.dashed")
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
            Text("No twins yet")
                .font(.callout.weight(.medium))
            Text("A twin is a second copy of an app with its own accounts and settings.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Add a Twin…", action: showAddWindow)
                .controlSize(.regular)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
    }

    private var footer: some View {
        HStack {
            Toggle("Open at login", isOn: Binding(
                get: { model.launchesAtLogin },
                set: { model.setLaunchesAtLogin($0) }
            ))
                .toggleStyle(.checkbox)
                .font(.caption)
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(.borderless)
                .font(.caption)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func showAddWindow() {
        openWindow(id: WindowID.add)
        WindowPresenter.bringToFront(title: WindowID.addTitle)
    }
}

/// Data of deleted twins that is still on disk. Twinly only points at it; removing it is the user's call.
private struct LeftoverBanner: View {
    let count: Int
    let show: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "externaldrive").foregroundStyle(.secondary)
            Text(count == 1 ? "1 data folder of a deleted twin" : "\(count) data folders of deleted twins")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button("Show", action: show)
                .buttonStyle(.link)
                .font(.caption)
                .help("Selects them in Finder. Drag them to the Bin if you no longer need the data.")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

private struct ErrorBanner: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).font(.caption).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: dismiss) { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .font(.caption)
        }
        .padding(10)
        .background(.orange.opacity(0.1))
    }
}

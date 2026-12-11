import AppKit
import Observation
import ServiceManagement
import TwinlyCore

/// App state: the list of twins, which ones are running, and the actions on them.
@MainActor
@Observable
final class TwinlyModel {
    private(set) var twins: [Twin] = []
    private(set) var running: Set<UUID> = []
    /// Twins whose bundle is being built or rebuilt right now.
    private(set) var busy: Set<UUID> = []
    /// Clones whose original app has been updated since they were built.
    private(set) var stale: Set<UUID> = []
    var errorMessage: String?

    let paths: TwinlyPaths
    private let store: TwinStore
    private let builder: BundleBuilder
    private var observers: [NSObjectProtocol] = []

    init(paths: TwinlyPaths = .standard) {
        self.paths = paths
        self.store = TwinStore(url: paths.storeURL)
        self.builder = BundleBuilder(paths: paths)
        do {
            twins = try store.load()
        } catch {
            errorMessage = "Couldn't read the twin list: \(error.localizedDescription)"
        }
        refreshRunning()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshRunning() }
            })
        }
    }

    // MARK: - Status

    /// Re-checks which twins run and which clones are out of date. Cheap enough to call whenever the menu opens.
    func refreshRunning() {
        stale = Set(twins.compactMap { twin in
            guard twin.strategy == .bundleClone, let current = try? AppInspector.inspect(twin.sourceAppURL) else { return nil }
            return current.version == twin.builtFromVersion ? nil : twin.id
        })
        running = Set(twins.compactMap { twin in
            guard let plan = try? LaunchPlanner.plan(for: twin, paths: paths) else { return nil }
            return TwinRuntime.runningApplication(for: plan) == nil ? nil : twin.id
        })
    }

    func isRunning(_ twin: Twin) -> Bool { running.contains(twin.id) }
    func isBusy(_ twin: Twin) -> Bool { busy.contains(twin.id) }

    func sourceIsMissing(_ twin: Twin) -> Bool {
        !FileManager.default.fileExists(atPath: twin.sourceAppPath)
    }

    /// A clone is a frozen copy, so it falls behind when the original app updates.
    func needsRebuild(_ twin: Twin) -> Bool { stale.contains(twin.id) }

    func icon(for twin: Twin) -> NSImage {
        let bundle = paths.appBundle(for: twin)
        let path = FileManager.default.fileExists(atPath: bundle.path) ? bundle.path : twin.sourceAppPath
        return NSWorkspace.shared.icon(forFile: path)
    }

    // MARK: - Actions

    func add(_ app: AppInfo, name: String) async {
        let twin = Twin(name: name.trimmingCharacters(in: .whitespaces), source: app)
        twins.append(twin)
        persist()
        await build(twin)
        refreshRunning()
    }

    func open(_ twin: Twin) async {
        do {
            if twin.strategy == .bundleClone, !FileManager.default.fileExists(atPath: paths.appBundle(for: twin).path) {
                await build(twin)
            }
            try await TwinRuntime.open(LaunchPlanner.plan(for: twin, paths: paths))
            try? await Task.sleep(for: .seconds(1))
            refreshRunning()
        } catch {
            errorMessage = "Couldn't open \(twin.name): \(error.localizedDescription)"
        }
    }

    /// Starts the original app as its own process, so it doesn't just bring a running twin forward.
    func openOriginal(of twin: Twin) async {
        do {
            try await TwinRuntime.openOriginal(appURL: twin.sourceAppURL)
        } catch {
            errorMessage = "Couldn't open the original app: \(error.localizedDescription)"
        }
    }

    func quit(_ twin: Twin) {
        guard let plan = try? LaunchPlanner.plan(for: twin, paths: paths) else { return }
        TwinRuntime.quit(plan)
    }

    /// Quits the twin and waits for it to exit. Shows an error and returns `false` if it won't quit.
    private func quitAndWait(_ twin: Twin) async -> Bool {
        guard let plan = try? LaunchPlanner.plan(for: twin, paths: paths) else { return true }
        if await TwinRuntime.quitAndWait(plan) { return true }
        errorMessage = "\(twin.name) didn't quit. Close it yourself, then try again."
        return false
    }

    func rebuild(_ twin: Twin) async {
        guard await quitAndWait(twin) else { return }
        var updated = twin
        if let current = try? AppInspector.inspect(twin.sourceAppURL) {
            updated.builtFromVersion = current.version
        }
        replace(updated)
        await build(updated)
        refreshRunning()
    }

    func rename(_ twin: Twin, to newName: String) async {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name != twin.name else { return }
        if isRunning(twin) && twin.strategy == .bundleClone {
            errorMessage = "Quit \(twin.name) before renaming it."
            return
        }
        try? builder.removeBundle(for: twin)
        var updated = twin
        updated.name = name
        replace(updated)
        await build(updated)
    }

    func delete(_ twin: Twin, removeData: Bool) async {
        // The twin must be gone first, or it writes its data folder again while shutting down.
        guard await quitAndWait(twin) else { return }
        do {
            try builder.removeBundle(for: twin)
        } catch {
            errorMessage = "Couldn't remove the app for \(twin.name): \(error.localizedDescription)"
        }
        if removeData {
            let data = paths.dataLocation(for: twin)
            if FileManager.default.fileExists(atPath: data.path) {
                do {
                    try FileManager.default.trashItem(at: data, resultingItemURL: nil)
                } catch {
                    // macOS protects other apps' sandbox containers; let the user remove it by hand.
                    NSWorkspace.shared.activateFileViewerSelecting([data])
                    errorMessage = "macOS protects \(twin.name)'s data folder. It's selected in Finder: drag it to the Bin to finish."
                }
            }
        }
        twins.removeAll { $0.id == twin.id }
        persist()
    }

    func revealApp(_ twin: Twin) {
        NSWorkspace.shared.activateFileViewerSelecting([paths.appBundle(for: twin)])
    }

    func revealData(_ twin: Twin) {
        let data = paths.dataLocation(for: twin)
        if FileManager.default.fileExists(atPath: data.path) {
            NSWorkspace.shared.activateFileViewerSelecting([data])
        } else {
            errorMessage = "\(twin.name) hasn't saved any data yet. Open it once first."
        }
    }

    // MARK: - Launch at login

    /// Mirrors the login item state. Stored (not computed) so the checkbox redraws when it changes.
    private(set) var launchesAtLogin = SMAppService.mainApp.status == .enabled

    func setLaunchesAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled { try service.register() } else { try service.unregister() }
        } catch {
            errorMessage = "Couldn't change the login item: \(error.localizedDescription)"
        }
        if enabled, service.status == .requiresApproval {
            errorMessage = "Allow Twinly in System Settings › General › Login Items to finish."
            SMAppService.openSystemSettingsLoginItems()
        }
        launchesAtLogin = service.status == .enabled
    }

    /// Picks up changes made in System Settings while Twinly was running.
    func refreshLoginItem() {
        launchesAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: - Private

    private func build(_ twin: Twin) async {
        busy.insert(twin.id)
        defer { busy.remove(twin.id) }
        let builder = self.builder
        do {
            try await Task.detached(priority: .userInitiated) { try builder.build(twin) }.value
        } catch {
            if let shellError = error as? ShellError { NSLog("Twinly: %@", shellError.details) }
            errorMessage = "Couldn't create \(twin.name). \(error.localizedDescription)"
        }
    }

    private func replace(_ twin: Twin) {
        guard let index = twins.firstIndex(where: { $0.id == twin.id }) else { return }
        twins[index] = twin
        persist()
    }

    private func persist() {
        do {
            try store.save(twins)
        } catch {
            errorMessage = "Couldn't save the twin list: \(error.localizedDescription)"
        }
    }
}

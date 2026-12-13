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
    /// Set when the list file exists but could be neither read nor set aside. Saving is then off,
    /// so the file, the only record of which data belongs to which twin, is not overwritten.
    private var listIsUnreadable = false

    init(paths: TwinlyPaths = .standard) {
        self.paths = paths
        self.store = TwinStore(url: paths.storeURL)
        self.builder = BundleBuilder(paths: paths)
        do {
            twins = try store.load()
        } catch let damaged as TwinStore.DamagedFile {
            errorMessage = damaged.localizedDescription
        } catch {
            listIsUnreadable = true
            errorMessage = "Twinly can't read its twin list, so changes won't be saved. \(error.localizedDescription)"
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
            guard twin.strategy == .bundleClone, let current = AppInspector.version(of: twin.sourceAppURL) else { return nil }
            return current == twin.builtFromVersion ? nil : twin.id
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

    /// Why this name can't be used for a twin, or `nil` if it is fine.
    func nameProblem(_ name: String, ignoring id: UUID? = nil) -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "Give the twin a name." }
        if Twin.nameIsTaken(name, in: twins, ignoring: id) {
            return "You already have a twin called “\(name)”. Pick another name."
        }
        // An app Twinly doesn't list (left from a damaged list, or put there by hand) must not be overwritten.
        let probe = Twin(id: id ?? UUID(), name: name, source: placeholderSource)
        let existing = twins.first { $0.id == id }.map { paths.appBundle(for: $0).path.lowercased() }
        let wanted = paths.appBundle(for: probe)
        if wanted.path.lowercased() != existing, FileManager.default.fileExists(atPath: wanted.path) {
            return "An app called “\(name)” is already in \(paths.applicationsDirectory.lastPathComponent). Pick another name."
        }
        return nil
    }

    private var placeholderSource: AppInfo {
        let url = URL(filePath: "/nonexistent.app")
        return AppInfo(url: url, name: "", bundleIdentifier: "", version: "", executableURL: url, kind: .native)
    }

    /// Creates a twin. Returns what went wrong, or `nil` on success; a twin that can't be built is not kept.
    func add(_ app: AppInfo, name: String) async -> String? {
        if let problem = nameProblem(name) { return problem }
        guard app.strategy != .unsupported else { return LaunchPlanError.unsupported(app.name).localizedDescription }
        let twin = Twin(name: name.trimmingCharacters(in: .whitespacesAndNewlines), source: app)
        twins.append(twin)
        persist()
        busy.insert(twin.id)
        defer { busy.remove(twin.id) }
        if let failure = await build(twin) {
            try? builder.removeBundle(for: twin)
            twins.removeAll { $0.id == twin.id }
            persist()
            return failure
        }
        refreshRunning()
        return nil
    }

    func open(_ twin: Twin) async {
        do {
            if twin.strategy == .bundleClone, !FileManager.default.fileExists(atPath: paths.appBundle(for: twin).path) {
                guard begin(twin) else { return }
                defer { busy.remove(twin.id) }
                if let failure = await build(twin) {
                    errorMessage = failure
                    return
                }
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

    /// Marks the twin as busy, or returns `false` if another operation on it is still going.
    /// Without this, a second click during the wait for a twin to quit could run two builds into the same
    /// staging folder, or delete a twin while it is being rebuilt.
    private func begin(_ twin: Twin) -> Bool {
        busy.insert(twin.id).inserted
    }

    func rebuild(_ twin: Twin) async {
        guard begin(twin) else { return }
        defer { busy.remove(twin.id) }
        guard await quitAndWait(twin) else { return }
        if let failure = await build(twin) { errorMessage = failure }
        refreshRunning()
    }

    func rename(_ twin: Twin, to newName: String) async {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != twin.name else { return }
        if let problem = nameProblem(name, ignoring: twin.id) {
            errorMessage = problem
            return
        }
        if isRunning(twin) && twin.strategy == .bundleClone {
            errorMessage = "Quit \(twin.name) before renaming it."
            return
        }
        guard begin(twin) else { return }
        defer { busy.remove(twin.id) }
        var updated = twin
        updated.name = name
        let oldBundle = paths.appBundle(for: twin)
        // "claude 2" → "Claude 2" is the same file on disk. The old app is then moved aside, not deleted,
        // so it can be put back if the new one can't be built (a copy can't be remade once its original is gone).
        let sameFile = oldBundle.path.lowercased() == paths.appBundle(for: updated).path.lowercased()
        let parked = paths.applicationsDirectory.appending(path: ".renaming-\(twin.shortID).app")
        let fm = FileManager.default
        if sameFile, fm.fileExists(atPath: oldBundle.path) {
            try? fm.removeItem(at: parked)
            do { try fm.moveItem(at: oldBundle, to: parked) } catch {
                errorMessage = "Couldn't rename \(twin.name): \(error.localizedDescription)"
                return
            }
        }
        replace(updated)
        if let failure = await build(updated) {
            // Keep the old name, and its app, rather than a twin with no app.
            errorMessage = failure
            replace(twin)
            if sameFile, fm.fileExists(atPath: parked.path) {
                try? fm.removeItem(at: oldBundle)
                try? fm.moveItem(at: parked, to: oldBundle)
            }
            return
        }
        if sameFile { try? fm.removeItem(at: parked) } else { try? builder.removeBundle(for: twin) }
    }

    func delete(_ twin: Twin, removeData: Bool) async {
        guard begin(twin) else { return }
        defer { busy.remove(twin.id) }
        // The twin must be gone first, or it writes its data folder again while shutting down.
        guard await quitAndWait(twin) else { return }
        do {
            try builder.removeBundle(for: twin)
        } catch {
            // Stop here: a twin that left the list while its app stayed behind could still be launched,
            // and would bring its data folder back.
            errorMessage = "Couldn't remove the app for \(twin.name): \(error.localizedDescription)"
            return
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

    /// Builds the twin's app. Returns what went wrong, or `nil` on success.
    private func build(_ twin: Twin) async -> String? {
        let builder = self.builder
        do {
            try await Task.detached(priority: .userInitiated) { try builder.build(twin) }.value
        } catch {
            if let shellError = error as? ShellError { NSLog("Twinly: %@", shellError.details) }
            return "Couldn't create \(twin.name). \(error.localizedDescription)"
        }
        // A copy is now as new as the original, whatever triggered the build (update, rename, repair).
        if twin.strategy == .bundleClone, let version = AppInspector.version(of: twin.sourceAppURL),
           var current = twins.first(where: { $0.id == twin.id }), current.builtFromVersion != version {
            current.builtFromVersion = version
            replace(current)
        }
        return nil
    }

    private func replace(_ twin: Twin) {
        guard let index = twins.firstIndex(where: { $0.id == twin.id }) else { return }
        twins[index] = twin
        persist()
    }

    private func persist() {
        guard !listIsUnreadable else { return }
        do {
            try store.save(twins)
        } catch {
            errorMessage = "Couldn't save the twin list: \(error.localizedDescription)"
        }
    }
}

import AppKit
import Observation
import ServiceManagement

/// What the model needs from running apps. Tests swap it for a fake, so no real app is started or quit.
@MainActor
public struct TwinRuntimeClient {
    public var isRunning: @MainActor (LaunchPlan) -> Bool
    public var open: @MainActor (LaunchPlan) async throws -> Void
    public var openOriginal: @MainActor (URL) async throws -> Void
    public var quit: @MainActor (LaunchPlan) -> Void
    public var quitAndWait: @MainActor (LaunchPlan) async -> Bool

    public init(
        isRunning: @escaping @MainActor (LaunchPlan) -> Bool,
        open: @escaping @MainActor (LaunchPlan) async throws -> Void,
        openOriginal: @escaping @MainActor (URL) async throws -> Void,
        quit: @escaping @MainActor (LaunchPlan) -> Void,
        quitAndWait: @escaping @MainActor (LaunchPlan) async -> Bool
    ) {
        self.isRunning = isRunning
        self.open = open
        self.openOriginal = openOriginal
        self.quit = quit
        self.quitAndWait = quitAndWait
    }

    public static var live: TwinRuntimeClient {
        TwinRuntimeClient(
            isRunning: { TwinRuntime.runningApplication(for: $0) != nil },
            open: { try await TwinRuntime.open($0) },
            openOriginal: { try await TwinRuntime.openOriginal(appURL: $0) },
            quit: { TwinRuntime.quit($0) },
            quitAndWait: { await TwinRuntime.quitAndWait($0) }
        )
    }
}

/// App state: the list of twins, which ones are running, and the actions on them.
///
/// It lives in the core package, not the app, so the parts that can lose a twin's app or data
/// (rename, delete, repair after a crash) are covered by tests.
@MainActor
@Observable
public final class TwinlyModel {
    public private(set) var twins: [Twin] = []
    public private(set) var running: Set<UUID> = []
    /// Twins whose bundle is being built or rebuilt right now.
    public private(set) var busy: Set<UUID> = []
    /// Clones whose original app has been updated since they were built.
    public private(set) var stale: Set<UUID> = []
    /// Data folders that belong to no twin any more.
    public private(set) var leftovers: [URL] = []
    public var errorMessage: String?

    public let paths: TwinlyPaths
    private let store: TwinStore
    private let builder: BundleBuilder
    private let runtime: TwinRuntimeClient
    private let containersDirectory: URL
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var startupWork: Task<Void, Never>?
    /// Set when the list file exists but can't be used (unreadable, or from a newer Twinly). Saving is then
    /// off, so the file, the only record of which data belongs to which twin, is not overwritten.
    private var listIsUnreadable = false

    public init(
        paths: TwinlyPaths = .standard,
        runtime: TwinRuntimeClient = .live,
        containersDirectory: URL = Leftovers.standardContainersDirectory
    ) {
        self.paths = paths
        self.store = TwinStore(url: paths.storeURL)
        self.builder = BundleBuilder(paths: paths)
        self.runtime = runtime
        self.containersDirectory = containersDirectory
        do {
            twins = try store.load()
        } catch let damaged as TwinStore.DamagedFile {
            // Every twin app carries its own list entry, so the list can be put together again.
            twins = builder.recoverTwins()
            if twins.isEmpty {
                errorMessage = damaged.localizedDescription
            } else {
                errorMessage = "The twin list was damaged, so Twinly rebuilt it from your twin apps (\(twins.count) found). The old file was kept as \(damaged.backupName)."
                persist()
            }
        } catch {
            listIsUnreadable = true
            errorMessage = "Twinly can't use its twin list, so changes won't be saved. \(error.localizedDescription)"
        }
        if !listIsUnreadable {
            builder.cleanUpInterruptedWork(twins: twins)
            let repainted = assignMissingBadgeColors()
            if !repainted.isEmpty {
                startupWork = Task { [weak self] in await self?.rebuildQuietly(repainted) }
            }
        }
        refreshRunning()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshRunning() }
            })
        }
    }

    /// Returns once the work started at launch (redrawing icons after an upgrade) has finished.
    public func waitForStartup() async {
        await startupWork?.value
    }

    /// Whether a twin's app is being built, replaced or removed right now. Quitting then would leave it half done.
    public var isWorking: Bool { !busy.isEmpty }

    public func waitUntilIdle() async {
        while isWorking { try? await Task.sleep(for: .milliseconds(100)) }
    }

    // MARK: - Status

    /// Re-checks which twins run and which clones are out of date. Cheap enough to call whenever the menu opens.
    public func refreshRunning() {
        stale = Set(twins.compactMap { twin in
            guard twin.strategy == .bundleClone, let current = AppInspector.version(of: twin.sourceAppURL) else { return nil }
            return current == twin.builtFromVersion ? nil : twin.id
        })
        running = Set(twins.compactMap { twin in
            guard let plan = try? LaunchPlanner.plan(for: twin, paths: paths) else { return nil }
            return runtime.isRunning(plan) ? twin.id : nil
        })
    }

    /// Looks for data folders without a twin. Not done while the list can't be used: every folder would
    /// look abandoned then.
    public func refreshLeftovers() {
        leftovers = listIsUnreadable ? [] : Leftovers.find(paths: paths, twins: twins, containersDirectory: containersDirectory)
    }

    public func isRunning(_ twin: Twin) -> Bool { running.contains(twin.id) }
    public func isBusy(_ twin: Twin) -> Bool { busy.contains(twin.id) }

    public func sourceIsMissing(_ twin: Twin) -> Bool {
        !FileManager.default.fileExists(atPath: twin.sourceAppPath)
    }

    /// A clone is a frozen copy, so it falls behind when the original app updates.
    public func needsRebuild(_ twin: Twin) -> Bool { stale.contains(twin.id) }

    public func icon(for twin: Twin) -> NSImage {
        let bundle = paths.appBundle(for: twin)
        let path = FileManager.default.fileExists(atPath: bundle.path) ? bundle.path : twin.sourceAppPath
        return NSWorkspace.shared.icon(forFile: path)
    }

    // MARK: - Actions

    /// Why this name can't be used for a twin, or `nil` if it is fine.
    public func nameProblem(_ name: String, ignoring id: UUID? = nil) -> String? {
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
    public func add(_ app: AppInfo, name: String) async -> String? {
        if let problem = nameProblem(name) { return problem }
        guard app.strategy != .unsupported else { return LaunchPlanError.unsupported(app.name).localizedDescription }
        let twin = Twin(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            source: app,
            badgeColorIndex: BadgeIcon.leastUsedColorIndex(among: twins)
        )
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

    public func open(_ twin: Twin) async {
        do {
            // A twin whose app has gone missing gets it back. A copy can't start without it; a data-folder
            // twin can (Twinly starts the original app itself), so there a failed repair doesn't stop the launch.
            if !FileManager.default.fileExists(atPath: paths.appBundle(for: twin).path) {
                guard begin(twin) else { return }
                defer { busy.remove(twin.id) }
                if let failure = await build(twin), twin.strategy == .bundleClone {
                    errorMessage = failure
                    return
                }
            }
            try await runtime.open(LaunchPlanner.plan(for: twin, paths: paths))
            try? await Task.sleep(for: .seconds(1))
            refreshRunning()
        } catch {
            errorMessage = "Couldn't open \(twin.name): \(error.localizedDescription)"
        }
    }

    /// Starts the original app as its own process, so it doesn't just bring a running twin forward.
    public func openOriginal(of twin: Twin) async {
        do {
            try await runtime.openOriginal(twin.sourceAppURL)
        } catch {
            errorMessage = "Couldn't open the original app: \(error.localizedDescription)"
        }
    }

    public func quit(_ twin: Twin) {
        guard let plan = try? LaunchPlanner.plan(for: twin, paths: paths) else { return }
        runtime.quit(plan)
    }

    /// Quits the twin and waits for it to exit. Shows an error and returns `false` if it won't quit.
    private func quitAndWait(_ twin: Twin) async -> Bool {
        guard let plan = try? LaunchPlanner.plan(for: twin, paths: paths) else { return true }
        if await runtime.quitAndWait(plan) { return true }
        errorMessage = "\(twin.name) didn't quit. Close it yourself, then try again."
        return false
    }

    /// Marks the twin as busy, or returns `false` if another operation on it is still going.
    /// Without this, a second click during the wait for a twin to quit could run two builds into the same
    /// staging folder, or delete a twin while it is being rebuilt.
    private func begin(_ twin: Twin) -> Bool {
        busy.insert(twin.id).inserted
    }

    public func rebuild(_ twin: Twin) async {
        guard begin(twin) else { return }
        defer { busy.remove(twin.id) }
        guard await quitAndWait(twin) else { return }
        if let failure = await build(twin) { errorMessage = failure }
        refreshRunning()
    }

    public func rename(_ twin: Twin, to newName: String) async {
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
        // If Twinly quits in between, `cleanUpInterruptedWork` puts it back at the next start.
        let sameFile = oldBundle.path.lowercased() == paths.appBundle(for: updated).path.lowercased()
        let parked = builder.parkedBundle(for: twin)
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

    public func delete(_ twin: Twin, removeData: Bool) async {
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
        refreshLeftovers()
    }

    public func revealApp(_ twin: Twin) {
        NSWorkspace.shared.activateFileViewerSelecting([paths.appBundle(for: twin)])
    }

    public func revealData(_ twin: Twin) {
        let data = paths.dataLocation(for: twin)
        if FileManager.default.fileExists(atPath: data.path) {
            NSWorkspace.shared.activateFileViewerSelecting([data])
        } else {
            errorMessage = "\(twin.name) hasn't saved any data yet. Open it once first."
        }
    }

    /// Selects the leftover data folders in Finder. Twinly doesn't delete them itself: macOS protects
    /// sandbox containers, and the user may have kept the data on purpose.
    public func revealLeftovers() {
        refreshLeftovers()
        if !leftovers.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(leftovers) }
    }

    // MARK: - Launch at login

    /// Mirrors the login item state. Stored (not computed) so the checkbox redraws when it changes.
    public private(set) var launchesAtLogin = SMAppService.mainApp.status == .enabled

    public func setLaunchesAtLogin(_ enabled: Bool) {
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
    public func refreshLoginItem() {
        launchesAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: - Private

    /// Gives every twin from an older list its own badge colour, and returns the twins whose icon has to be
    /// drawn again for it.
    ///
    /// A copy keeps the colour its icon already has: redrawing it would mean copying and signing the whole app
    /// again. A launcher is rebuilt in a moment, so those get a colour no other twin uses.
    private func assignMissingBadgeColors() -> [Twin] {
        guard twins.contains(where: { $0.badgeColorIndex == nil }) else { return [] }
        for index in twins.indices where twins[index].badgeColorIndex == nil && twins[index].strategy != .dataDirectory {
            twins[index].badgeColorIndex = BadgeIcon.colorIndex(for: twins[index])
        }
        var repainted: [Twin] = []
        for index in twins.indices where twins[index].badgeColorIndex == nil {
            twins[index].badgeColorIndex = BadgeIcon.leastUsedColorIndex(among: twins.filter { $0.badgeColorIndex != nil })
            repainted.append(twins[index])
        }
        persist()
        return repainted
    }

    /// Rebuilds launchers without reporting failures: a twin whose original app is gone simply keeps its old icon.
    private func rebuildQuietly(_ twins: [Twin]) async {
        for twin in twins where begin(twin) {
            _ = await build(twin)
            busy.remove(twin.id)
        }
    }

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

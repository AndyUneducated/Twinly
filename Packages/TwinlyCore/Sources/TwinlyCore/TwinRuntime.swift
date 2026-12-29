import AppKit
import Foundation

/// Finds and starts running twins.
@MainActor
public enum TwinRuntime {
    /// The running process that belongs to this twin, if any.
    public static func runningApplication(for plan: LaunchPlan) -> NSRunningApplication? {
        let target = plan.executableURL.resolvingSymlinksInPath().path
        return NSWorkspace.shared.runningApplications.first { app in
            guard let exe = app.executableURL?.resolvingSymlinksInPath().path, exe == target else { return false }
            guard let marker = plan.identifyingArgument else { return true }
            return ProcessArguments.arguments(of: app.processIdentifier)?.contains(marker) ?? false
        }
    }

    /// Brings a running twin to the front, or starts it.
    public static func open(_ plan: LaunchPlan) async throws {
        if let running = runningApplication(for: plan) {
            bringForward(running)
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = plan.createsNewInstance
        configuration.arguments = plan.arguments
        configuration.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: plan.appURL, configuration: configuration)
    }

    /// The original app's own process (one without a `--user-data-dir` argument), if it is running.
    public static func runningOriginal(appURL: URL) -> NSRunningApplication? {
        let bundle = appURL.resolvingSymlinksInPath().path
        return NSWorkspace.shared.runningApplications.first { app in
            guard app.bundleURL?.resolvingSymlinksInPath().path == bundle else { return false }
            let arguments = ProcessArguments.arguments(of: app.processIdentifier) ?? []
            return !arguments.contains { $0.hasPrefix("--user-data-dir=") }
        }
    }

    /// Opens the original app as its own process. Needed when a data-folder twin is already running:
    /// a plain click on the original's Dock icon would bring the twin forward instead, because both share
    /// the same bundle identifier.
    public static func openOriginal(appURL: URL) async throws {
        if let running = runningOriginal(appURL: appURL) {
            bringForward(running)
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
    }

    /// Since macOS 14 an app only comes to the front if the active app lets it. Twinly is the active app
    /// while its menu is open, so it has to hand activation over; a bare `activate()` can be ignored.
    private static func bringForward(_ app: NSRunningApplication) {
        if let twinly = NSApp, twinly.isActive { twinly.yieldActivation(to: app) }
        app.activate()
    }

    public static func quit(_ plan: LaunchPlan) {
        runningApplication(for: plan)?.terminate()
    }

    /// Asks the twin to quit and waits until it has exited, so its files can be replaced or removed safely.
    /// Returns `false` if it is still running after `timeout` (for example, a "Save changes?" prompt is open).
    @discardableResult
    public static func quitAndWait(_ plan: LaunchPlan, timeout: Duration = .seconds(10)) async -> Bool {
        guard let app = runningApplication(for: plan) else { return true }
        app.terminate()
        let deadline = ContinuousClock.now + timeout
        while !app.isTerminated, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(200))
        }
        return app.isTerminated
    }
}

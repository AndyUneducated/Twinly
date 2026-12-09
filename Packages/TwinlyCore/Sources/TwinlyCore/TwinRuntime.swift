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
            running.activate()
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = plan.createsNewInstance
        configuration.arguments = plan.arguments
        configuration.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: plan.appURL, configuration: configuration)
    }

    public static func quit(_ plan: LaunchPlan) {
        runningApplication(for: plan)?.terminate()
    }
}

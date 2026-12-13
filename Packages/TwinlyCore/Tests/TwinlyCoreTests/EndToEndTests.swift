import AppKit
import Foundation
import Testing
@testable import TwinlyCore

/// Launches real twins of installed apps, checks that Twinly can see them running next to the original,
/// then quits only the twins. Opens windows on screen, so it only runs when asked:
///
///     TWINLY_E2E=1 swift test --filter EndToEnd
private let e2eEnabled = ProcessInfo.processInfo.environment["TWINLY_E2E"] == "1"
private func installed(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

@Suite("EndToEnd", .serialized, .enabled(if: e2eEnabled))
@MainActor
struct EndToEndTests {
    /// Fixed IDs so repeated runs reuse the same data folders and sandbox containers instead of piling up new ones.
    static let ids: [String: UUID] = [
        "Claude": UUID(uuidString: "E2EC1A00-0000-0000-0000-000000000001")!,
        "Cursor": UUID(uuidString: "E2EC0500-0000-0000-0000-000000000002")!,
        "Google Chrome": UUID(uuidString: "E2EC4E00-0000-0000-0000-000000000003")!,
        "WeChat": UUID(uuidString: "E2EBEC40-0000-0000-0000-000000000004")!,
    ]

    static let paths = TwinlyPaths(
        supportDirectory: URL(filePath: "/tmp/twinly-e2e/Support"),
        applicationsDirectory: URL(filePath: "/tmp/twinly-e2e/Applications")
    )

    @Test(arguments: ["Claude", "Cursor", "Google Chrome"])
    func dataDirectoryTwinRunsAlongsideOriginal(appName: String) async throws {
        let appPath = "/Applications/\(appName).app"
        try #require(installed(appPath), "\(appName) is not installed")
        let twin = try makeTwin(appPath: appPath, name: "\(appName) E2E", id: Self.ids[appName]!)
        #expect(twin.strategy == .dataDirectory)

        try BundleBuilder(paths: Self.paths).build(twin)
        let plan = try LaunchPlanner.plan(for: twin, paths: Self.paths)
        TwinRuntime.quit(plan)

        // Start through the generated launcher, exactly as the Dock or Spotlight would.
        try Shell.run("/usr/bin/open", [Self.paths.appBundle(for: twin).path])
        let running = try await waitForRunning(plan)
        #expect(running.processIdentifier != 0)

        // The profile folder was created and used.
        #expect(FileManager.default.fileExists(atPath: Self.paths.profileDirectory(for: twin).path))

        // Opening again focuses the same process instead of starting another one.
        try await TwinRuntime.open(plan)
        try await Task.sleep(for: .seconds(2))
        #expect(TwinRuntime.runningApplication(for: plan)?.processIdentifier == running.processIdentifier)

        // The original app can run next to the twin as a separate process.
        let originalWasRunning = TwinRuntime.runningOriginal(appURL: twin.sourceAppURL) != nil
        try await TwinRuntime.openOriginal(appURL: twin.sourceAppURL)
        let original = try await waitFor(timeout: 20) { TwinRuntime.runningOriginal(appURL: twin.sourceAppURL) }
        #expect(original.processIdentifier != running.processIdentifier)
        #expect(TwinRuntime.runningApplication(for: plan)?.processIdentifier == running.processIdentifier)

        // Quitting waits for the real exit, which is what makes deleting a twin's data safe.
        #expect(await TwinRuntime.quitAndWait(plan, timeout: .seconds(20)))
        #expect(TwinRuntime.runningApplication(for: plan) == nil)

        // Starting a stopped twin directly (what clicking its row in the menu does).
        try await TwinRuntime.open(plan)
        let reopened = try await waitForRunning(plan)
        reopened.terminate()
        if !originalWasRunning { original.terminate() }
        try await waitForExit(plan)

        // Removing the twin's app also makes macOS forget it.
        try BundleBuilder(paths: Self.paths).removeBundle(for: twin)
        #expect(!FileManager.default.fileExists(atPath: Self.paths.appBundle(for: twin).path))
    }

    @Test(.enabled(if: installed("/Applications/WeChat.app")))
    func wechatCloneRunsAlongsideOriginal() async throws {
        let twin = try makeTwin(appPath: "/Applications/WeChat.app", name: "WeChat E2E", id: Self.ids["WeChat"]!)
        #expect(twin.strategy == .bundleClone)
        try BundleBuilder(paths: Self.paths).build(twin)
        let plan = try LaunchPlanner.plan(for: twin, paths: Self.paths)

        let originalWasRunning = NSRunningApplication.runningApplications(withBundleIdentifier: "com.tencent.xinWeChat")
            .contains { $0.executableURL?.path.hasPrefix("/Applications/WeChat.app") == true }
        if !originalWasRunning { try Shell.run("/usr/bin/open", ["-a", "/Applications/WeChat.app"]) }

        try await TwinRuntime.open(plan)
        let clone = try await waitForRunning(plan, timeout: 30)
        try await Task.sleep(for: .seconds(5)) // WeChat crashes a few seconds in when its identity is wrong
        #expect(!clone.isTerminated, "the clone quit or crashed after launch")
        #expect(NSRunningApplication.runningApplications(withBundleIdentifier: "com.tencent.xinWeChat")
            .contains { !$0.isTerminated }, "the original WeChat is not running next to the clone")
        #expect(FileManager.default.fileExists(atPath: Self.paths.sandboxContainer(for: twin).path))

        clone.forceTerminate()
        if !originalWasRunning {
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.tencent.xinWeChat").forEach { $0.forceTerminate() }
        }
        try await waitForExit(plan)
        try BundleBuilder(paths: Self.paths).removeBundle(for: twin)
    }

    // MARK: - Helpers

    private func makeTwin(appPath: String, name: String, id: UUID) throws -> Twin {
        Twin(id: id, name: name, source: try AppInspector.inspect(URL(filePath: appPath)))
    }

    private func waitForRunning(_ plan: LaunchPlan, timeout: Double = 20) async throws -> NSRunningApplication {
        try await waitFor(timeout: timeout) { TwinRuntime.runningApplication(for: plan) }
    }

    private func waitFor(timeout: Double, _ probe: () -> NSRunningApplication?) async throws -> NSRunningApplication {
        let deadline = Date.now.addingTimeInterval(timeout)
        while Date.now < deadline {
            if let app = probe() { return app }
            try await Task.sleep(for: .milliseconds(500))
        }
        throw CocoaError(.executableLoad, userInfo: [NSLocalizedDescriptionKey: "app did not start in \(timeout) s"])
    }

    private func waitForExit(_ plan: LaunchPlan) async throws {
        for _ in 0..<30 where TwinRuntime.runningApplication(for: plan) != nil {
            try await Task.sleep(for: .milliseconds(500))
        }
        #expect(TwinRuntime.runningApplication(for: plan) == nil, "twin is still running")
    }
}

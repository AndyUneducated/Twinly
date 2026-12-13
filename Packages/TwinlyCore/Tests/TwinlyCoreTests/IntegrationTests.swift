import Foundation
import Testing
@testable import TwinlyCore

private func installed(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

/// Classifies apps that are really installed on this Mac. Each test is skipped when the app is missing,
/// so CI machines without them still pass.
@Suite("Installed apps")
struct InstalledAppTests {
    @Test(.enabled(if: installed("/Applications/Claude.app")))
    func claudeDesktop() throws {
        let info = try AppInspector.inspect(URL(filePath: "/Applications/Claude.app"))
        #expect(info.kind == .electron)
        #expect(info.strategy == .dataDirectory)
        #expect(!info.isVSCodeFamily)
    }

    @Test(.enabled(if: installed("/Applications/Cursor.app")))
    func cursor() throws {
        let info = try AppInspector.inspect(URL(filePath: "/Applications/Cursor.app"))
        #expect(info.kind == .electron)
        #expect(info.isVSCodeFamily)
    }

    @Test(.enabled(if: installed("/Applications/Google Chrome.app")))
    func chrome() throws {
        let info = try AppInspector.inspect(URL(filePath: "/Applications/Google Chrome.app"))
        #expect(info.kind == .chromium)
        #expect(info.executableURL.lastPathComponent == "Google Chrome")
    }

    @Test(.enabled(if: installed("/Applications/WeChat.app")))
    func wechat() throws {
        let info = try AppInspector.inspect(URL(filePath: "/Applications/WeChat.app"))
        #expect(info.kind == .sandboxed)
        #expect(info.strategy == .bundleClone)
        #expect(info.entitlements["com.apple.security.app-sandbox"] == .bool(true))
    }

    @Test(.enabled(if: installed("/System/Applications/Calculator.app")))
    func systemAppIsSandboxedOrNative() throws {
        let info = try AppInspector.inspect(URL(filePath: "/System/Applications/Calculator.app"))
        #expect(info.kind == .sandboxed || info.kind == .native)
    }
}

/// Builds real bundles on disk (needs `codesign`, which every Mac has).
@Suite("Bundle building")

struct BundleBuildingTests {
    @Test func launcherBundleIsCreatedAndSigned() throws {
        let fx = try Fixtures(); defer { fx.cleanUp() }
        let app = try fx.makeApp("Chatty", bundleID: "com.example.chatty", frameworks: ["Electron Framework.framework"])
        let twin = Twin(name: "Chatty 2", source: try AppInspector.inspect(app))
        let builder = BundleBuilder(paths: fx.paths)
        try builder.build(twin)

        let bundle = fx.paths.appBundle(for: twin)
        let script = try String(contentsOf: bundle.appending(path: "Contents/MacOS/launch"), encoding: .utf8)
        #expect(script.contains("--user-data-dir=\(fx.paths.profileDirectory(for: twin).path)"))
        #expect(FileManager.default.isExecutableFile(atPath: bundle.appending(path: "Contents/MacOS/launch").path))
        #expect(FileManager.default.fileExists(atPath: bundle.appending(path: "Contents/Resources/TwinlyIcon.icns").path))
        try Shell.run("/usr/bin/codesign", ["--verify", bundle.path])

        // Rebuilding replaces the bundle in place.
        try builder.build(twin)
        try builder.removeBundle(for: twin)
        #expect(!FileManager.default.fileExists(atPath: bundle.path))
    }

    @Test func buildingFailsClearlyWhenTheOriginalIsGone() throws {
        let fx = try Fixtures(); defer { fx.cleanUp() }
        let app = try fx.makeApp("Chatty", bundleID: "com.example.chatty", frameworks: ["Electron Framework.framework"])
        let twin = Twin(name: "Chatty 2", source: try AppInspector.inspect(app))
        let builder = BundleBuilder(paths: fx.paths)
        try builder.build(twin)
        try FileManager.default.removeItem(at: app)

        #expect(throws: LaunchPlanError.sourceMissing("Chatty")) { try builder.build(twin) }
        // The twin's existing app is left alone, so a copy keeps working after its original is uninstalled.
        #expect(FileManager.default.fileExists(atPath: fx.paths.appBundle(for: twin).path))
    }

    @Test func cloneOfASandboxedAppHasNewIdentity() throws {
        let fx = try Fixtures(); defer { fx.cleanUp() }
        let app = try fx.makeSignedSandboxedApp("Messenger", bundleID: "com.example.messenger", entitlements: [
            "com.apple.security.app-sandbox": true,
            "com.apple.security.application-groups": ["com.example.messenger"],
            "com.apple.security.network.client": true,
            "com.apple.application-identifier": "TEAM.com.example.messenger",
        ])
        let source = try AppInspector.inspect(app)
        #expect(source.kind == .sandboxed)

        let twin = Twin(name: "Messenger Work", source: source)
        try BundleBuilder(paths: fx.paths).build(twin)

        let clone = fx.paths.appBundle(for: twin)
        let info = try AppInspector.inspect(clone)
        #expect(info.bundleIdentifier == twin.cloneBundleIdentifier)
        #expect(info.name == "Messenger Work")
        #expect(info.kind == .sandboxed)
        #expect(info.entitlements["com.apple.application-identifier"] == nil)
        #expect(info.entitlements["com.apple.security.application-groups"] == .array([.string("com.example.messenger")]))
        try Shell.run("/usr/bin/codesign", ["--verify", "--strict", clone.path])
        #expect(!FileManager.default.fileExists(atPath: clone.appending(path: "Contents/PlugIns").path))
        // The original is untouched.
        #expect(try AppInspector.inspect(app).bundleIdentifier == "com.example.messenger")
    }
}

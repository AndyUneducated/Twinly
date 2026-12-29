import Foundation
import Testing
@testable import TwinlyCore

@Suite("App inspection")
struct InspectionTests {
    @Test func electronAppIsDetected() throws {
        let fx = try Fixtures(); defer { fx.cleanUp() }
        let app = try fx.makeApp("Chatty", bundleID: "com.example.chatty", frameworks: ["Electron Framework.framework"])
        let info = try AppInspector.inspect(app)
        #expect(info.kind == .electron)
        #expect(info.strategy == .dataDirectory)
        #expect(info.name == "Chatty")
        #expect(info.version == "1.2.3")
        #expect(info.executableURL.lastPathComponent == "Chatty")
    }

    @Test func chromiumBrowserIsDetected() throws {
        let fx = try Fixtures(); defer { fx.cleanUp() }
        let app = try fx.makeApp("Browser", bundleID: "com.example.browser", chromiumFramework: "Browser Framework.framework")
        #expect(try AppInspector.inspect(app).kind == .chromium)
    }

    @Test func frameworkWithoutHelpersIsNotChromium() throws {
        let fx = try Fixtures(); defer { fx.cleanUp() }
        let app = try fx.makeApp("Plain", bundleID: "com.example.plain", frameworks: ["Sparkle Framework.framework"])
        #expect(try AppInspector.inspect(app).kind == .native)
    }

    @Test func vscodeFamilyIsDetected() throws {
        let fx = try Fixtures(); defer { fx.cleanUp() }
        let app = try fx.makeApp("Editor", bundleID: "com.example.editor",
                                 frameworks: ["Electron Framework.framework"], vscodeProduct: true)
        #expect(try AppInspector.inspect(app).isVSCodeFamily)
    }

    @Test func sandboxEntitlementMeansSandboxed() {
        let sandbox: [String: PropertyListValue] = ["com.apple.security.app-sandbox": .bool(true)]
        let kind = AppInspector.classify(bundle: URL(filePath: "/nonexistent.app"), entitlements: sandbox)
        #expect(kind == .sandboxed)
        #expect(IsolationStrategy.for(kind) == .bundleClone)
    }

    @Test func sandboxWinsOverElectron() throws {
        // A sandboxed Electron app can't write to a data folder outside its container, so it must be copied.
        let fx = try Fixtures(); defer { fx.cleanUp() }
        let app = try fx.makeApp("StoreElectron", bundleID: "com.example.se", frameworks: ["Electron Framework.framework"])
        let kind = AppInspector.classify(bundle: app, entitlements: ["com.apple.security.app-sandbox": .bool(true)])
        #expect(kind == .sandboxed)
    }

    @Test func versionIsReadWithoutFullInspection() throws {
        let fx = try Fixtures(); defer { fx.cleanUp() }
        let app = try fx.makeApp("Versioned", bundleID: "com.example.v")
        #expect(AppInspector.version(of: app) == "1.2.3")
        #expect(AppInspector.version(of: fx.root.appending(path: "Gone.app")) == nil)

        // An update that only bumps the build number still counts as a new version.
        let plistURL = app.appending(path: "Contents/Info.plist")
        var info = try PropertyListSerialization.propertyList(from: Data(contentsOf: plistURL), format: nil) as! [String: Any]
        info["CFBundleVersion"] = "456"
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: plistURL)
        #expect(AppInspector.version(of: app) == "1.2.3 (456)")
    }

    @Test func rejectsNonApps() {
        #expect(throws: InspectionError.self) { try AppInspector.inspect(URL(filePath: "/tmp/file.txt")) }
    }
}

@Suite("Launch planning")
struct LaunchPlanTests {
    let paths = TwinlyPaths(supportDirectory: URL(filePath: "/S"), applicationsDirectory: URL(filePath: "/A"))

    @Test func dataDirectoryTwinGetsItsOwnFolder() throws {
        let twin = Twin(name: "Claude 2", source: .sample(kind: .electron, name: "Claude", path: "/Applications/Claude.app"))
        let plan = try LaunchPlanner.plan(for: twin, paths: paths)
        let profile = "/S/Profiles/\(twin.shortID)"
        #expect(plan.appURL.path == "/Applications/Claude.app")
        #expect(plan.arguments == ["--user-data-dir=\(profile)"])
        #expect(plan.createsNewInstance)
        #expect(plan.identifyingArgument == "--user-data-dir=\(profile)")
        #expect(plan.executableURL.path == "/Applications/Claude.app/Contents/MacOS/Claude")
    }

    @Test func vscodeFamilyAlsoSeparatesExtensions() throws {
        let twin = Twin(name: "Cursor 2", source: .sample(kind: .electron, name: "Cursor", vscode: true))
        let plan = try LaunchPlanner.plan(for: twin, paths: paths)
        #expect(plan.arguments.count == 2)
        #expect(plan.arguments[1] == "--extensions-dir=/S/Profiles/\(twin.shortID)/extensions")
    }

    @Test func cloneTwinLaunchesTheCopy() throws {
        let twin = Twin(name: "WeChat Work", source: .sample(kind: .sandboxed, name: "WeChat"))
        let plan = try LaunchPlanner.plan(for: twin, paths: paths)
        #expect(plan.appURL.path == "/A/WeChat Work.app")
        #expect(plan.arguments.isEmpty)
        #expect(!plan.createsNewInstance)
        #expect(plan.identifyingArgument == nil)
        #expect(plan.executableURL.path == "/A/WeChat Work.app/Contents/MacOS/WeChat")
    }

    @Test func unsupportedTwinThrows() {
        let twin = Twin(name: "X", source: .sample(kind: .native))
        #expect(throws: LaunchPlanError.self) { try LaunchPlanner.plan(for: twin, paths: paths) }
    }

    @Test func launcherScriptQuotesPaths() throws {
        let plan = LaunchPlan(
            appURL: URL(filePath: "/Applications/It's App.app"),
            arguments: ["--user-data-dir=/Users/me/Library/Application Support/Twinly/P"],
            createsNewInstance: true,
            executableURL: URL(filePath: "/x"),
            identifyingArgument: nil
        )
        let script = BundleBuilder.launcherScript(for: plan)
        #expect(script.hasPrefix("#!/bin/sh\n"))
        #expect(script.contains(#"exec /usr/bin/open -n -a '/Applications/It'\''s App.app' --args '--user-data-dir=/Users/me/Library/Application Support/Twinly/P'"#))
    }
}

@Suite("Clone identity")
struct CloneTests {
    @Test func teamBoundEntitlementsAreDropped() {
        let source: [String: PropertyListValue] = [
            "com.apple.security.app-sandbox": .bool(true),
            "com.apple.security.application-groups": .array([.string("TEAM.com.vendor.app")]),
            "com.apple.security.network.client": .bool(true),
            "com.apple.application-identifier": .string("TEAM.com.vendor.app"),
            "com.apple.developer.team-identifier": .string("TEAM"),
            "com.apple.developer.associated-domains": .array([.string("webcredentials:x")]),
            "keychain-access-groups": .array([.string("TEAM.com.vendor.app")]),
        ]
        let result = BundleBuilder.cloneEntitlements(source)
        #expect(Set(result.keys) == [
            "com.apple.security.app-sandbox",
            "com.apple.security.application-groups",
            "com.apple.security.network.client",
        ])
        // The app group must survive unchanged: WeChat crashes if it is renamed.
        #expect(result["com.apple.security.application-groups"] == .array([.string("TEAM.com.vendor.app")]))
    }

    @Test func cloneInfoGetsNewIdentity() throws {
        let twin = Twin(name: "WeChat Work", source: .sample(kind: .sandboxed, bundleID: "com.tencent.xinWeChat"))
        let info = try BundleBuilder.cloneInfo(
            ["CFBundleIdentifier": "com.tencent.xinWeChat", "CFBundleIconName": "AppIcon", "SUFeedURL": "https://x"],
            twin: twin
        )
        #expect(info["CFBundleIdentifier"] as? String == "com.tencent.xinWeChat.twinly.\(twin.shortID)")
        #expect(info["CFBundleName"] as? String == "WeChat Work")
        #expect(info["CFBundleIconFile"] as? String == BundleBuilder.iconFileName)
        #expect(info["CFBundleIconName"] == nil)
        #expect(info["SUFeedURL"] == nil)
    }

    @Test func cloneIdentifierIsStable() {
        let id = UUID(uuidString: "ABCDEF12-3456-7890-ABCD-EF1234567890")!
        let twin = Twin(id: id, name: "W", source: .sample(kind: .sandboxed, bundleID: "com.v.app"))
        #expect(twin.shortID == "abcdef12")
        #expect(twin.cloneBundleIdentifier == "com.v.app.twinly.abcdef12")
    }
}

@Suite("Model and storage")
struct ModelTests {
    @Test func storeRoundTrips() throws {
        let fx = try Fixtures(); defer { fx.cleanUp() }
        let store = TwinStore(url: fx.paths.storeURL)
        #expect(try store.load().isEmpty)
        let twins = [
            Twin(name: "Claude 2", source: .sample(kind: .electron)),
            Twin(name: "WeChat Work", source: .sample(kind: .sandboxed)),
        ]
        try store.save(twins)
        #expect(try store.load() == twins.map { var t = $0; t.createdAt = Date(timeIntervalSince1970: floor($0.createdAt.timeIntervalSince1970)); return t })
    }

    @Test func profileSocketPathStaysUnderUnixLimit() {
        // "<profile>/3.33-main.sock" must fit in sockaddr_un.sun_path (104 bytes) for VS Code forks.
        let twin = Twin(name: "Cursor 2", source: .sample(kind: .electron, vscode: true))
        let socket = TwinlyPaths.standard.profileDirectory(for: twin).appending(path: "3.33-main.sock").path
        #expect(socket.utf8.count < 104, "\(socket) is \(socket.utf8.count) bytes")
    }

    @Test func fileSafeNameStripsSlashes() {
        #expect(Twin(name: " Work/Home: 2 ", source: .sample(kind: .electron)).fileSafeName == "Work-Home- 2")
        #expect(Twin(name: "  ", source: .sample(kind: .electron)).fileSafeName.hasPrefix("Twin "))
    }

    @Test func fileSafeNameIsNeverHiddenOrTooLong() {
        #expect(Twin(name: "..hidden", source: .sample(kind: .electron)).fileSafeName == "hidden")
        #expect(Twin(name: "...", source: .sample(kind: .electron)).fileSafeName.hasPrefix("Twin "))
        let long = Twin(name: String(repeating: "x", count: 400), source: .sample(kind: .electron))
        #expect(long.fileSafeName.count == 100)
    }

    @Test func namesThatShareAFileAreTaken() {
        let app = AppInfo.sample(kind: .electron)
        let work = Twin(name: "Claude Work", source: app)
        let twins = [work, Twin(name: "A/B", source: app)]
        #expect(Twin.nameIsTaken("Claude Work", in: twins))
        #expect(Twin.nameIsTaken("claude work ", in: twins), "file names ignore case and outer spaces")
        #expect(Twin.nameIsTaken("A:B", in: twins), "both become A-B on disk")
        #expect(!Twin.nameIsTaken("Claude Home", in: twins))
        #expect(!Twin.nameIsTaken("CLAUDE WORK", in: twins, ignoring: work.id), "a twin may keep its own name")
    }

    @Test func damagedStoreIsSetAsideNotOverwritten() throws {
        let fx = try Fixtures(); defer { fx.cleanUp() }
        let store = TwinStore(url: fx.paths.storeURL)
        try FileManager.default.createDirectory(at: fx.paths.supportDirectory, withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: fx.paths.storeURL)

        #expect(throws: TwinStore.DamagedFile.self) { try store.load() }
        let files = try FileManager.default.contentsOfDirectory(atPath: fx.paths.supportDirectory.path)
        #expect(files.count == 1 && files[0].hasPrefix("twins.damaged-"), "\(files)")
        let kept = try String(contentsOf: fx.paths.supportDirectory.appending(path: files[0]), encoding: .utf8)
        #expect(kept == "{ not json")
        #expect(try store.load().isEmpty, "the next start begins with a fresh list")
    }

    @Test func badgeTextUsesLastWord() {
        #expect(BadgeIcon.badgeText(for: "Claude 2") == "2")
        #expect(BadgeIcon.badgeText(for: "WeChat work") == "W")
        #expect(BadgeIcon.badgeText(for: "") == "2")
    }

    @Test func propertyListKeepsBooleansApart() {
        let dict = PropertyListValue.dictionary(fromAny: ["a": true, "b": 1, "c": 1.5, "d": ["x"]])
        #expect(dict["a"] == .bool(true))
        #expect(dict["b"] == .int(1))
        #expect(dict["c"] == .double(1.5))
        #expect(dict["d"] == .array([.string("x")]))
    }
}

@Suite("Process arguments")
struct ProcessArgumentTests {
    @Test func parsesProcargs2Layout() {
        var buffer: [UInt8] = []
        withUnsafeBytes(of: Int32(3)) { buffer += $0 }
        buffer += Array("/bin/app".utf8) + [0, 0, 0]
        buffer += Array("/bin/app".utf8) + [0]
        buffer += Array("--user-data-dir=/tmp/a b".utf8) + [0]
        buffer += Array("-x".utf8) + [0]
        buffer += Array("PATH=/usr/bin".utf8) + [0] // environment follows; must be ignored
        #expect(ProcessArguments.parse(procargs2: buffer) == ["--user-data-dir=/tmp/a b", "-x"])
    }

    @Test func readsOwnProcess() {
        #expect(ProcessArguments.arguments(of: getpid()) != nil)
    }
}

@Suite("App catalog")
struct CatalogTests {
    @Test func scanFindsAppsAndSortsSupportedFirst() throws {
        let fx = try Fixtures(); defer { fx.cleanUp() }
        try fx.makeApp("Zed Native", bundleID: "com.example.zed")
        try fx.makeApp("Alpha Native", bundleID: "com.example.alpha")
        try fx.makeApp("Mid Electron", bundleID: "com.example.mid", frameworks: ["Electron Framework.framework"])
        let apps = AppCatalog.scan([fx.root])
        #expect(apps.map(\.name) == ["Mid Electron", "Alpha Native", "Zed Native"])
    }

    @Test func scanSkipsExcludedFolders() throws {
        let fx = try Fixtures(); defer { fx.cleanUp() }
        try fx.makeApp("Keep", bundleID: "com.example.keep")
        let excluded = fx.root.appending(path: "Twinly")
        try FileManager.default.createDirectory(at: excluded, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: try fx.makeApp("Twin", bundleID: "com.example.twin"),
                                         to: excluded.appending(path: "Twin.app"))
        #expect(AppCatalog.scan([fx.root], excluding: [excluded]).map(\.name) == ["Keep"])
    }

    @Test func exclusionMatchesWholeFolderNames() throws {
        // Excluding ".../Twinly" must not hide a sibling such as ".../TwinlyNotes.app".
        let fx = try Fixtures(); defer { fx.cleanUp() }
        try fx.makeApp("TwinlyNotes", bundleID: "com.example.notes")
        let apps = AppCatalog.scan([fx.root], excluding: [fx.root.appending(path: "Twinly")])
        #expect(apps.map(\.name) == ["TwinlyNotes"])
    }

    @Test func suggestedNameCountsUp() {
        let app = AppInfo.sample(kind: .electron, name: "Claude")
        #expect(AppCatalog.suggestedName(for: app, existing: []) == "Claude 2")
        let taken = [Twin(name: "Claude 2", source: app), Twin(name: "Claude 3", source: app)]
        #expect(AppCatalog.suggestedName(for: app, existing: taken) == "Claude 4")
    }

    @Test func suggestedNameIgnoresCase() {
        // "claude 2" and "Claude 2" would be the same file, so creating the second one is refused.
        let app = AppInfo.sample(kind: .electron, name: "Claude")
        #expect(AppCatalog.suggestedName(for: app, existing: [Twin(name: "claude 2", source: app)]) == "Claude 3")
    }
}

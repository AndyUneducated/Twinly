import Foundation
import Testing
@testable import TwinlyCore

/// Stands in for real running apps: records what the model asks for and starts nothing.
@MainActor
final class FakeRuntime {
    var running = false
    var refusesToQuit = false
    var opened: [LaunchPlan] = []

    var client: TwinRuntimeClient {
        TwinRuntimeClient(
            isRunning: { _ in self.running },
            open: { self.opened.append($0) },
            openOriginal: { _ in },
            quit: { _ in self.running = false },
            quitAndWait: { _ in
                if self.refusesToQuit { return false }
                self.running = false
                return true
            }
        )
    }
}

/// The model's actions against real files in a temporary folder. Data-folder twins are used throughout:
/// their launcher apps build in a fraction of a second.
@Suite("Twin actions")
@MainActor
struct TwinActionTests {
    let fx: Fixtures
    let runtime = FakeRuntime()
    let app: AppInfo

    init() throws {
        fx = try Fixtures()
        app = try AppInspector.inspect(
            fx.makeApp("Chatty", bundleID: "com.example.chatty", frameworks: ["Electron Framework.framework"]))
    }

    private func makeModel() -> TwinlyModel {
        TwinlyModel(paths: fx.paths, runtime: runtime.client, containersDirectory: fx.root.appending(path: "Containers"))
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private var hiddenItems: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: fx.paths.applicationsDirectory.path)) ?? [])
            .filter { $0.hasPrefix(".") }
    }

    @Test func newTwinsGetAppsAndDifferentColours() async throws {
        defer { fx.cleanUp() }
        let model = makeModel()
        for name in ["chatty2@example.com", "chatty3@example.com", "chatty4@example.com"] {
            #expect(await model.add(app, name: name) == nil)
        }
        #expect(model.twins.allSatisfy { exists(fx.paths.appBundle(for: $0)) })
        #expect(Set(model.twins.map(\.badgeColorIndex)).count == 3)
        #expect(model.twins.map { BadgeIcon.badgeText(for: $0.name) } == ["2", "3", "4"])
        #expect(try TwinStore(url: fx.paths.storeURL).load().map(\.badgeColorIndex) == model.twins.map(\.badgeColorIndex))
        #expect(!model.isWorking)
    }

    @Test func aTwinThatCannotBeBuiltIsNotKept() async throws {
        defer { fx.cleanUp() }
        let model = makeModel()
        try FileManager.default.removeItem(at: app.url)
        #expect(await model.add(app, name: "Chatty 2") != nil)
        #expect(model.twins.isEmpty)
        #expect(try TwinStore(url: fx.paths.storeURL).load().isEmpty)
        #expect(hiddenItems.isEmpty, "nothing half-built is left behind")
    }

    @Test func renamingMovesTheApp() async throws {
        defer { fx.cleanUp() }
        let model = makeModel()
        _ = await model.add(app, name: "Chatty 2")
        let old = fx.paths.appBundle(for: model.twins[0])
        await model.rename(model.twins[0], to: "Chatty Work")
        #expect(model.twins[0].name == "Chatty Work")
        #expect(!exists(old))
        #expect(exists(fx.paths.appBundle(for: model.twins[0])))
        #expect(model.errorMessage == nil)
    }

    @Test func renamingOnlyTheCaseKeepsOneApp() async throws {
        defer { fx.cleanUp() }
        let model = makeModel()
        _ = await model.add(app, name: "chatty 2")
        await model.rename(model.twins[0], to: "Chatty 2")
        #expect(model.twins[0].name == "Chatty 2")
        let apps = try FileManager.default.contentsOfDirectory(atPath: fx.paths.applicationsDirectory.path)
        #expect(apps == ["Chatty 2.app"], "\(apps)")
    }

    @Test func aFailedRenamePutsTheOldAppBack() async throws {
        defer { fx.cleanUp() }
        let model = makeModel()
        _ = await model.add(app, name: "chatty 2")
        try FileManager.default.removeItem(at: app.url) // the new app can't be built any more
        await model.rename(model.twins[0], to: "Chatty 2")
        #expect(model.twins[0].name == "chatty 2")
        #expect(model.errorMessage != nil)
        #expect(BundleBuilder.recordedTwin(in: fx.paths.appBundle(for: model.twins[0]))?.name == "chatty 2")
        #expect(hiddenItems.isEmpty)
        #expect(try TwinStore(url: fx.paths.storeURL).load().map(\.name) == ["chatty 2"])
    }

    @Test func renamingToATakenNameIsRefused() async throws {
        defer { fx.cleanUp() }
        let model = makeModel()
        _ = await model.add(app, name: "Chatty 2")
        _ = await model.add(app, name: "Chatty 3")
        await model.rename(model.twins[1], to: "chatty 2")
        #expect(model.twins.map(\.name) == ["Chatty 2", "Chatty 3"])
        #expect(model.errorMessage != nil)
    }

    @Test func deletingRemovesTheAppAndReportsKeptData() async throws {
        defer { fx.cleanUp() }
        let model = makeModel()
        _ = await model.add(app, name: "Chatty 2")
        let twin = model.twins[0]
        let data = fx.paths.profileDirectory(for: twin)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        model.refreshLeftovers()
        #expect(model.leftovers.isEmpty, "data of a listed twin is not a leftover")

        runtime.running = true
        await model.delete(twin, removeData: false)
        #expect(model.twins.isEmpty)
        #expect(!runtime.running, "the twin was quit first")
        #expect(!exists(fx.paths.appBundle(for: twin)))
        #expect(model.leftovers.map(\.lastPathComponent) == [twin.shortID])
        #expect(try TwinStore(url: fx.paths.storeURL).load().isEmpty)
    }

    @Test func aTwinThatWillNotQuitIsNotDeleted() async throws {
        defer { fx.cleanUp() }
        let model = makeModel()
        _ = await model.add(app, name: "Chatty 2")
        let twin = model.twins[0]
        runtime.running = true
        runtime.refusesToQuit = true
        await model.delete(twin, removeData: false)
        #expect(model.twins == [twin])
        #expect(exists(fx.paths.appBundle(for: twin)))
        #expect(model.errorMessage != nil)
        #expect(!model.isBusy(twin))
    }

    @Test func openingPutsAMissingLauncherBack() async throws {
        defer { fx.cleanUp() }
        let model = makeModel()
        _ = await model.add(app, name: "Chatty 2")
        let twin = model.twins[0]
        try FileManager.default.removeItem(at: fx.paths.appBundle(for: twin))
        await model.open(twin)
        #expect(exists(fx.paths.appBundle(for: twin)))
        #expect(runtime.opened.map(\.identifyingArgument) == ["--user-data-dir=\(fx.paths.profileDirectory(for: twin).path)"])
    }

    // MARK: - Starting up after something went wrong

    @Test func aDamagedListIsRebuiltFromTheApps() async throws {
        defer { fx.cleanUp() }
        let first = makeModel()
        _ = await first.add(app, name: "Chatty 2")
        _ = await first.add(app, name: "Chatty Work")
        try Data("{ not json".utf8).write(to: fx.paths.storeURL)

        let model = makeModel()
        // Dates are stored to the second, so compare what identifies a twin and its data.
        func identity(_ twins: [Twin]) -> [String] { twins.map { "\($0.id) \($0.name) \($0.badgeColorIndex ?? -1)" }.sorted() }
        #expect(identity(model.twins) == identity(first.twins), "same twins")
        #expect(model.errorMessage?.contains("rebuilt") == true)
        #expect(identity(try TwinStore(url: fx.paths.storeURL).load()) == identity(first.twins), "and saved again")
    }

    @Test func aListFromANewerTwinlyIsLeftAlone() async throws {
        defer { fx.cleanUp() }
        try FileManager.default.createDirectory(at: fx.paths.supportDirectory, withIntermediateDirectories: true)
        let newer = Data(#"{"version": 2, "twins": [{"somethingNew": true}]}"#.utf8)
        try newer.write(to: fx.paths.storeURL)

        let model = makeModel()
        #expect(model.twins.isEmpty)
        #expect(model.errorMessage != nil)
        _ = await model.add(app, name: "Chatty 2")
        #expect(try Data(contentsOf: fx.paths.storeURL) == newer, "neither moved aside nor overwritten")
        #expect(try FileManager.default.contentsOfDirectory(atPath: fx.paths.supportDirectory.path) == ["twins.json"])
    }

    @Test func workInterruptedByAQuitIsTidiedUp() async throws {
        defer { fx.cleanUp() }
        let first = makeModel()
        _ = await first.add(app, name: "Chatty 2")
        _ = await first.add(app, name: "Chatty 3")
        let builder = BundleBuilder(paths: fx.paths)
        let fm = FileManager.default
        // Twinly quit while "Chatty 2" was moved aside for a rename, and while something else was being built.
        try fm.moveItem(at: fx.paths.appBundle(for: first.twins[0]), to: builder.parkedBundle(for: first.twins[0]))
        // "Chatty 3" got its new app, so the one moved aside is no longer needed.
        try fm.copyItem(at: fx.paths.appBundle(for: first.twins[1]), to: builder.parkedBundle(for: first.twins[1]))
        try fm.createDirectory(at: fx.paths.applicationsDirectory.appending(path: ".staging-abc-123.app"),
                               withIntermediateDirectories: true)
        // An app moved aside for a twin that is not in the list may be the only copy; it stays.
        let stranger = fx.paths.applicationsDirectory.appending(path: ".renaming-00000000.app")
        try fm.createDirectory(at: stranger, withIntermediateDirectories: true)

        let model = makeModel()
        #expect(model.twins.allSatisfy { exists(fx.paths.appBundle(for: $0)) })
        #expect(hiddenItems == [stranger.lastPathComponent], "\(hiddenItems)")
    }

    @Test func twinsFromAnOlderListGetDifferentColours() async throws {
        defer { fx.cleanUp() }
        // Same first byte in every ID: the old rule gave all three the same colour.
        let old = (1...3).map { n in
            Twin(id: UUID(uuidString: "0A000000-0000-0000-0000-00000000000\(n)")!, name: "Chatty \(n + 1)", source: app)
        }
        #expect(Set(old.map(BadgeIcon.colorIndex)).count == 1)
        try TwinStore(url: fx.paths.storeURL).save(old)

        let model = makeModel()
        await model.waitForStartup()
        #expect(Set(model.twins.map(\.badgeColorIndex)).count == 3)
        #expect(!model.twins.contains { $0.badgeColorIndex == nil })
        for twin in model.twins {
            #expect(BundleBuilder.recordedTwin(in: fx.paths.appBundle(for: twin)) == twin, "the icon was redrawn")
        }
        #expect(try TwinStore(url: fx.paths.storeURL).load().map(\.badgeColorIndex) == model.twins.map(\.badgeColorIndex))
    }
}

@Suite("Badges and names")
struct BadgeTests {
    @Test func badgeTextTellsAccountsApart() {
        #expect(BadgeIcon.badgeText(for: "claude2@example.com") == "2")
        #expect(BadgeIcon.badgeText(for: "claude6@example.com") == "6")
        #expect(BadgeIcon.badgeText(for: "Chrome 12") == "12")
        #expect(BadgeIcon.badgeText(for: "Build 2026") == "26")
        #expect(BadgeIcon.badgeText(for: "work@example.com") == "W")
        #expect(BadgeIcon.badgeText(for: "微信 工作") == "工")
        #expect(BadgeIcon.badgeText(for: "  ") == "2")
    }

    @Test func leastUsedColourComesFirst() {
        let app = AppInfo.sample(kind: .electron)
        #expect(BadgeIcon.leastUsedColorIndex(among: []) == 0)
        let twins = [0, 1, 1, 2].map { Twin(name: "T", source: app, badgeColorIndex: $0) }
        #expect(BadgeIcon.leastUsedColorIndex(among: twins) == 3)
        let all = BadgeIcon.palette.indices.map { Twin(name: "T", source: app, badgeColorIndex: $0) }
        #expect(BadgeIcon.leastUsedColorIndex(among: all + [all[0]]) == 1, "once all are used, the rarest one")
    }

    @Test func aStoredColourOutsideThePaletteFallsBack() {
        let twin = Twin(name: "T", source: .sample(kind: .electron), badgeColorIndex: 99)
        #expect(BadgeIcon.palette.indices.contains(BadgeIcon.colorIndex(for: twin)))
    }

    @Test func fileNamesFitInBytesNotJustCharacters() {
        let twin = Twin(name: String(repeating: "微", count: 100), source: .sample(kind: .electron))
        #expect("\(twin.fileSafeName).app".utf8.count <= 255)
        #expect(!twin.fileSafeName.isEmpty)
    }

    @Test func anOlderListWithoutColoursStillLoads() throws {
        let fx = try Fixtures(); defer { fx.cleanUp() }
        try FileManager.default.createDirectory(at: fx.paths.supportDirectory, withIntermediateDirectories: true)
        let json = #"""
        {"version": 1, "twins": [{"id": "0A000000-0000-0000-0000-000000000001", "name": "Claude 2",
          "sourceAppPath": "/Applications/Claude.app", "sourceBundleIdentifier": "com.example.claude",
          "strategy": "dataDirectory", "builtFromVersion": "1.0", "isVSCodeFamily": false,
          "executableName": "Claude", "createdAt": "2026-12-12T10:00:00Z"}]}
        """#
        try Data(json.utf8).write(to: fx.paths.storeURL)
        let twins = try TwinStore(url: fx.paths.storeURL).load()
        #expect(twins.map(\.name) == ["Claude 2"])
        #expect(twins[0].badgeColorIndex == nil)
    }
}

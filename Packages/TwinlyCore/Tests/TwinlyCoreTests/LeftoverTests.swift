import Foundation
import Testing
@testable import TwinlyCore

@Suite("Leftover data")
struct LeftoverTests {
    private func makeFolder(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    @Test func onlyUnknownProfileFoldersAreReported() throws {
        let fx = try Fixtures(); defer { fx.cleanUp() }
        let twin = Twin(name: "Sample 2", source: .sample(kind: .electron))
        let profiles = fx.paths.supportDirectory.appending(path: "Profiles")
        // Not valid hex, so it can never match the twin's random shortID.
        let orphan = profiles.appending(path: "orphaned")
        try makeFolder(fx.paths.profileDirectory(for: twin))
        try makeFolder(orphan)
        // Neither hidden entries nor plain files are twin data.
        try makeFolder(profiles.appending(path: ".hidden"))
        try Data().write(to: profiles.appending(path: "file.txt"))

        let found = Leftovers.find(
            paths: fx.paths, twins: [twin], containersDirectory: fx.root.appending(path: "Containers"))
        #expect(found.map(\.path) == [orphan.path])
    }

    @Test func onlyUnknownTwinContainersAreReported() throws {
        let fx = try Fixtures(); defer { fx.cleanUp() }
        let twin = Twin(name: "Chat 2", source: .sample(kind: .sandboxed, bundleID: "com.example.chat"))
        let containers = fx.root.appending(path: "Containers")
        let orphan = containers.appending(path: "com.example.chat.twinly.deadbeef")
        try makeFolder(containers.appending(path: twin.cloneBundleIdentifier))
        try makeFolder(orphan)
        try makeFolder(containers.appending(path: "com.example.other"))

        let found = Leftovers.find(paths: fx.paths, twins: [twin], containersDirectory: containers)
        #expect(found.map(\.path) == [orphan.path])
    }

    @Test func missingFoldersMeanNoLeftovers() throws {
        let fx = try Fixtures(); defer { fx.cleanUp() }
        let found = Leftovers.find(
            paths: fx.paths, twins: [], containersDirectory: fx.root.appending(path: "Containers"))
        #expect(found.isEmpty)
    }
}

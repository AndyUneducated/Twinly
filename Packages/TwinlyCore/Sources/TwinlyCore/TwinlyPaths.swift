import Foundation

/// Where Twinly keeps everything on disk. Injected so tests can use a temporary folder.
public struct TwinlyPaths: Sendable, Equatable {
    /// `~/Library/Application Support/Twinly`
    public var supportDirectory: URL
    /// `~/Applications/Twinly`: one launchable app per twin, visible to Spotlight, Launchpad and the Dock.
    public var applicationsDirectory: URL

    public init(supportDirectory: URL, applicationsDirectory: URL) {
        self.supportDirectory = supportDirectory
        self.applicationsDirectory = applicationsDirectory
    }

    public static var standard: TwinlyPaths {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let home = fm.homeDirectoryForCurrentUser
        return TwinlyPaths(
            supportDirectory: support.appending(path: "Twinly"),
            applicationsDirectory: home.appending(path: "Applications/Twinly")
        )
    }

    public var storeURL: URL { supportDirectory.appending(path: "twins.json") }

    /// Data folder passed to `--user-data-dir` for the `dataDirectory` strategy.
    ///
    /// Kept short on purpose: VS Code forks put a Unix socket in this folder, and Unix socket paths are limited
    /// to 104 bytes. When the path is too long, Cursor falls back to its default socket, and then the original
    /// app and the twin talk to each other instead of running separately.
    public func profileDirectory(for twin: Twin) -> URL {
        supportDirectory.appending(path: "Profiles").appending(path: twin.shortID)
    }

    /// The launchable bundle for a twin: a small launcher, or the clone itself.
    public func appBundle(for twin: Twin) -> URL {
        applicationsDirectory.appending(path: "\(twin.fileSafeName).app")
    }

    /// Where macOS keeps a sandboxed clone's private data.
    public func sandboxContainer(for twin: Twin) -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Containers")
            .appending(path: twin.cloneBundleIdentifier)
    }

    /// The folder that holds the twin's own data, whatever the strategy.
    public func dataLocation(for twin: Twin) -> URL {
        switch twin.strategy {
        case .bundleClone: sandboxContainer(for: twin)
        case .dataDirectory, .unsupported: profileDirectory(for: twin)
        }
    }
}

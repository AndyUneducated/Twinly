import Foundation

/// The engine family an app is built on. It decides how a second, isolated copy can be run.
public enum AppKind: String, Codable, Sendable, Equatable {
    /// Chromium-based browser (Chrome, Edge, Brave, Arc...). Honours `--user-data-dir`.
    case chromium
    /// Electron app (Claude, Cursor, Slack...). Honours `--user-data-dir` through Chromium.
    case electron
    /// App Sandbox app whose data lives in a container keyed by its bundle identifier (WeChat...).
    case sandboxed
    /// Anything else: native, non-sandboxed apps with no generic isolation hook.
    case native
}

/// What Twinly learned about an app bundle on disk.
public struct AppInfo: Sendable, Equatable {
    public var url: URL
    public var name: String
    public var bundleIdentifier: String
    public var version: String
    public var executableURL: URL
    public var kind: AppKind
    /// VS Code forks (Cursor, VS Code, Windsurf) keep extensions outside the data directory,
    /// so they also need `--extensions-dir` to be fully separate.
    public var isVSCodeFamily: Bool
    public var entitlements: [String: PropertyListValue]

    public init(
        url: URL,
        name: String,
        bundleIdentifier: String,
        version: String,
        executableURL: URL,
        kind: AppKind,
        isVSCodeFamily: Bool = false,
        entitlements: [String: PropertyListValue] = [:]
    ) {
        self.url = url
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.executableURL = executableURL
        self.kind = kind
        self.isVSCodeFamily = isVSCodeFamily
        self.entitlements = entitlements
    }

    /// The isolation strategy Twinly uses for this kind of app.
    public var strategy: IsolationStrategy { IsolationStrategy.for(kind) }
}

/// How a twin is kept apart from the original app.
public enum IsolationStrategy: String, Codable, Sendable, Equatable {
    /// Launch the original app again with its own data directory.
    case dataDirectory
    /// Make a re-signed copy of the app with a new bundle identifier, so macOS gives it its own sandbox container.
    case bundleClone
    /// No reliable way to isolate this app.
    case unsupported

    public static func `for`(_ kind: AppKind) -> IsolationStrategy {
        switch kind {
        case .chromium, .electron: .dataDirectory
        case .sandboxed: .bundleClone
        case .native: .unsupported
        }
    }

    public var title: String {
        switch self {
        case .dataDirectory: "Separate data folder"
        case .bundleClone: "Sandboxed copy"
        case .unsupported: "Not supported"
        }
    }

    public var explanation: String {
        switch self {
        case .dataDirectory:
            "Runs the original app again with its own data folder. Nothing in the app is modified."
        case .bundleClone:
            "Creates a re-signed copy with a new identity, so macOS gives it its own private storage. Rebuild it after the original app updates."
        case .unsupported:
            "This app has no generic hook for isolation. A separate macOS user account is the reliable option."
        }
    }
}

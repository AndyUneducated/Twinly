import Foundation

/// One extra, isolated copy of an app that the user can launch.
public struct Twin: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    /// Shown in the list and used for the launcher name, e.g. "Claude Work".
    public var name: String
    public var sourceAppPath: String
    public var sourceBundleIdentifier: String
    public var strategy: IsolationStrategy
    /// Version of the source app when the twin was (re)built. A clone is stale once this differs.
    public var builtFromVersion: String
    public var isVSCodeFamily: Bool
    public var executableName: String
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        source: AppInfo,
        createdAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.sourceAppPath = source.url.path
        self.sourceBundleIdentifier = source.bundleIdentifier
        self.strategy = source.strategy
        self.builtFromVersion = source.version
        self.isVSCodeFamily = source.isVSCodeFamily
        self.executableName = source.executableURL.lastPathComponent
        self.createdAt = createdAt
    }

    public var sourceAppURL: URL { URL(filePath: sourceAppPath) }

    /// Short, stable token used in bundle identifiers and folder names.
    public var shortID: String {
        String(id.uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
    }

    /// Bundle identifier of the clone, for the `bundleClone` strategy.
    public var cloneBundleIdentifier: String { "\(sourceBundleIdentifier).twinly.\(shortID)" }

    /// A file-system-safe version of the name, for launcher and clone bundles.
    public var fileSafeName: String {
        let cleaned = Self.fileSafeName(for: name)
        return cleaned.isEmpty ? "Twin \(shortID)" : cleaned
    }

    /// No path separators, no leading dot (that would hide the app), and short enough for a file name.
    static func fileSafeName(for name: String) -> String {
        var cleaned = name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        return String(cleaned.prefix(100)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Two twins can't share a name: their apps would be the same file in `~/Applications/Twinly`.
    /// File names are compared without case, as the default macOS file system does.
    public static func nameIsTaken(_ name: String, in twins: [Twin], ignoring id: UUID? = nil) -> Bool {
        let wanted = fileSafeName(for: name).lowercased()
        return twins.contains { $0.id != id && $0.fileSafeName.lowercased() == wanted }
    }
}

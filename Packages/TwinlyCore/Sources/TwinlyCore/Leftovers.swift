import Foundation

/// Finds data that outlived its twin: the user kept it when deleting the twin, or macOS refused to trash a container.
/// Nothing else points to these folders, so without this they would take up space unseen.
public enum Leftovers {
    /// `~/Library/Containers`, where macOS keeps the data of sandboxed apps.
    public static var standardContainersDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Containers")
    }

    /// Data folders that belong to no twin in the list, sorted by path. A missing folder simply has no leftovers.
    public static func find(
        paths: TwinlyPaths,
        twins: [Twin],
        containersDirectory: URL = standardContainersDirectory
    ) -> [URL] {
        let found = profiles(in: paths.supportDirectory.appending(path: "Profiles"), twins: twins)
            + containers(in: containersDirectory, twins: twins)
        return found.sorted { $0.path < $1.path }
    }

    /// Any twin's `shortID` protects a folder, whatever its strategy: showing too little is safer than offering
    /// data that is still in use for deletion.
    private static func profiles(in directory: URL, twins: [Twin]) -> [URL] {
        let known = Set(twins.map(\.shortID))
        return names(in: directory)
            .filter { !$0.hasPrefix(".") && !known.contains($0) }
            .map { directory.appending(path: $0) }
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }

    /// Goes by name alone. macOS protects other apps' containers, and looking inside one can raise a permission prompt.
    private static func containers(in directory: URL, twins: [Twin]) -> [URL] {
        let known = Set(twins.map(\.cloneBundleIdentifier))
        return names(in: directory)
            .filter { $0.contains(".twinly.") && !known.contains($0) }
            .map { directory.appending(path: $0) }
    }

    private static func names(in directory: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    }
}

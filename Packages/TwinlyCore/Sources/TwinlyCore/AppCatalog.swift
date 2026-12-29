import Foundation

/// Lists the apps installed on this Mac, so the user can pick one instead of browsing for it.
public enum AppCatalog {
    public static var standardDirectories: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [URL(filePath: "/Applications"), home.appending(path: "Applications")]
    }

    /// Inspects every `.app` directly inside the given folders (and one level of sub-folders such as
    /// `/Applications/Utilities`), skipping Twinly's own bundles. Supported apps come first, then by name.
    public static func scan(_ directories: [URL] = standardDirectories, excluding excluded: [URL] = []) -> [AppInfo] {
        let fm = FileManager.default
        let excludedPaths = Set(excluded.map { $0.standardizedFileURL.path })
        var seen = Set<String>()
        var found: [AppInfo] = []

        func consider(_ url: URL, depth: Int) {
            let path = url.standardizedFileURL.path
            guard !excludedPaths.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) else { return }
            if url.pathExtension == "app" {
                if let info = try? AppInspector.inspect(url), seen.insert(info.bundleIdentifier).inserted,
                   !info.bundleIdentifier.hasPrefix("com.andyuneducated.Twinly") {
                    found.append(info)
                }
            } else if depth > 0, (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                for child in (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey])) ?? [] {
                    consider(child, depth: depth - 1)
                }
            }
        }

        for directory in directories {
            for child in (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey])) ?? [] {
                consider(child, depth: 1)
            }
        }
        return sorted(found)
    }

    static func sorted(_ apps: [AppInfo]) -> [AppInfo] {
        apps.sorted { a, b in
            let aSupported = a.strategy != .unsupported
            let bSupported = b.strategy != .unsupported
            if aSupported != bSupported { return aSupported }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    /// "Claude 2", then "Claude 3" if that name is taken, and so on.
    /// Uses the same rule as creating a twin, so a suggestion is never refused as a duplicate.
    public static func suggestedName(for app: AppInfo, existing: [Twin]) -> String {
        // File-safe names are cut at 100 characters; a longer name would lose its number and never be free.
        let base = app.name.prefix(90)
        var number = 2
        while Twin.nameIsTaken("\(base) \(number)", in: existing) { number += 1 }
        return "\(base) \(number)"
    }
}

import AppKit
import CoreServices
import Foundation

/// Builds the launchable bundle for each twin in `~/Applications/Twinly`:
/// - `dataDirectory` twins get a tiny launcher app that starts the original app with its own data folder.
/// - `bundleClone` twins get a full copy of the app with a new bundle identifier, re-signed ad hoc.
public struct BundleBuilder: Sendable {
    public var paths: TwinlyPaths

    public init(paths: TwinlyPaths) {
        self.paths = paths
    }

    public static let iconFileName = "TwinlyIcon"

    /// Creates or replaces the twin's bundle. Safe to call again (rebuild after an app update or a rename).
    public func build(_ twin: Twin) throws {
        guard FileManager.default.fileExists(atPath: twin.sourceAppPath) else {
            throw LaunchPlanError.sourceMissing(twin.sourceAppURL.deletingPathExtension().lastPathComponent)
        }
        try FileManager.default.createDirectory(at: paths.applicationsDirectory, withIntermediateDirectories: true)
        let staging = paths.applicationsDirectory.appending(path: ".staging-\(twin.shortID)-\(UUID().uuidString.prefix(8)).app")
        try? FileManager.default.removeItem(at: staging)
        defer { try? FileManager.default.removeItem(at: staging) }

        switch twin.strategy {
        case .dataDirectory: try makeLauncher(twin, at: staging)
        case .bundleClone: try makeClone(twin, at: staging)
        case .unsupported: throw LaunchPlanError.unsupported(twin.name)
        }

        let destination = paths.appBundle(for: twin)
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: staging)
        } else {
            try FileManager.default.moveItem(at: staging, to: destination)
        }
        // Make Launch Services pick up the new icon and identity straight away.
        LSRegisterURL(destination as CFURL, true)
    }

    public func removeBundle(for twin: Twin) throws {
        let bundle = paths.appBundle(for: twin)
        if FileManager.default.fileExists(atPath: bundle.path) {
            // Otherwise macOS keeps offering the deleted twin in "Open With" and Spotlight for a while.
            _ = try? Shell.run(Self.lsregister, ["-u", bundle.path])
            try FileManager.default.removeItem(at: bundle)
        }
    }

    private static let lsregister =
        "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

    // MARK: - The twin's record inside its app

    /// Every twin app carries its own entry of the twin list in its Info.plist. If the list file is lost
    /// or damaged, the list is rebuilt from the apps, and each twin finds its data folder again.
    static let recordKey = "TwinlyTwin"

    static func record(of twin: Twin) throws -> String {
        String(decoding: try TwinStore.encoder.encode(twin), as: UTF8.self)
    }

    static func recordedTwin(in bundle: URL) -> Twin? {
        guard let data = try? Data(contentsOf: bundle.appending(path: "Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let record = info[recordKey] as? String
        else { return nil }
        return try? TwinStore.decoder.decode(Twin.self, from: Data(record.utf8))
    }

    /// The twins whose apps are in `~/Applications/Twinly`, oldest first.
    public func recoverTwins() -> [Twin] {
        var seen = Set<UUID>()
        return visibleApps()
            .compactMap(Self.recordedTwin)
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.createdAt < $1.createdAt }
    }

    /// Tidies up after Twinly quit or crashed in the middle of a build or a rename. Call once at start,
    /// before anything is built.
    /// - A half-built app (`.staging-…`) is removed; a copied app can be a gigabyte of hidden files.
    /// - An app moved aside for a rename (`.renaming-…`) is put back if its twin has no app, and removed if
    ///   the twin got its new one. With no twin to go by it is left alone: it may be the only copy.
    public func cleanUpInterruptedWork(twins: [Twin]) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: paths.applicationsDirectory.path)) ?? [] {
            let item = paths.applicationsDirectory.appending(path: name)
            if name.hasPrefix(".staging-") {
                try? fm.removeItem(at: item)
            } else if name.hasPrefix(Self.parkedPrefix) {
                let owner = twins.first { parkedBundle(for: $0).lastPathComponent == name }
                if let owner, !fm.fileExists(atPath: paths.appBundle(for: owner).path) {
                    try? fm.moveItem(at: item, to: paths.appBundle(for: owner))
                } else if owner != nil {
                    try? fm.removeItem(at: item)
                }
            }
        }
    }

    private static let parkedPrefix = ".renaming-"

    /// Where a twin's app waits while a rename that only changes upper and lower case rebuilds it.
    public func parkedBundle(for twin: Twin) -> URL {
        paths.applicationsDirectory.appending(path: "\(Self.parkedPrefix)\(twin.shortID).app")
    }

    private func visibleApps() -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: paths.applicationsDirectory.path)) ?? []
        return names.filter { !$0.hasPrefix(".") && $0.hasSuffix(".app") }
            .map { paths.applicationsDirectory.appending(path: $0) }
    }

    // MARK: - Launcher

    func makeLauncher(_ twin: Twin, at bundle: URL) throws {
        let plan = try LaunchPlanner.plan(for: twin, paths: paths)
        let contents = bundle.appending(path: "Contents")
        let macOS = contents.appending(path: "MacOS")
        let resources = contents.appending(path: "Resources")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)

        let script = Self.launcherScript(for: plan)
        let executable = macOS.appending(path: "launch")
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)

        let info: [String: Any] = [
            "CFBundleIdentifier": "com.andyuneducated.Twinly.launcher.\(twin.shortID)",
            "CFBundleName": twin.name,
            "CFBundleDisplayName": twin.name,
            "CFBundleExecutable": "launch",
            "CFBundlePackageType": "APPL",
            "CFBundleIconFile": Self.iconFileName,
            "CFBundleShortVersionString": "1.0",
            "LSUIElement": true,
            Self.recordKey: try Self.record(of: twin),
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appending(path: "Info.plist"))
        try writeIcon(for: twin, into: resources)
        try Shell.run("/usr/bin/codesign", ["--force", "--sign", "-", bundle.path])
    }

    /// The launcher is a shell script so it keeps working even when Twinly itself is not running.
    public static func launcherScript(for plan: LaunchPlan) -> String {
        var parts = ["exec", "/usr/bin/open"]
        if plan.createsNewInstance { parts.append("-n") }
        parts += ["-a", shellQuote(plan.appURL.path)]
        if !plan.arguments.isEmpty {
            parts.append("--args")
            parts += plan.arguments.map(shellQuote)
        }
        return "#!/bin/sh\n# Generated by Twinly. Rebuild the twin in Twinly instead of editing this file.\n"
            + parts.joined(separator: " ") + "\n"
    }

    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: - Clone

    func makeClone(_ twin: Twin, at bundle: URL) throws {
        try Shell.run("/usr/bin/ditto", [twin.sourceAppPath, bundle.path])
        let contents = bundle.appending(path: "Contents")
        // A downloaded original carries the quarantine flag; on a re-signed copy it would make Gatekeeper
        // block the first launch. The copy is made by the user from an app they already run.
        _ = try? Shell.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", bundle.path])

        // App extensions and store receipts are tied to the original identity and would clash with it.
        for leftover in ["PlugIns", "_MASReceipt", "embedded.provisionprofile"] {
            try? FileManager.default.removeItem(at: contents.appending(path: leftover))
        }

        let plistURL = contents.appending(path: "Info.plist")
        let data = try Data(contentsOf: plistURL)
        guard var info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw InspectionError.missingInfoPlist(bundle)
        }
        info = try Self.cloneInfo(info, twin: twin)
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: plistURL)
        try writeIcon(for: twin, into: contents.appending(path: "Resources"))

        let entitlements = Self.cloneEntitlements(AppInspector.readEntitlements(of: twin.sourceAppURL))
        let entitlementsFile = FileManager.default.temporaryDirectory.appending(path: "twinly-\(twin.shortID).entitlements")
        try PropertyListValue.xmlData(entitlements).write(to: entitlementsFile)
        defer { try? FileManager.default.removeItem(at: entitlementsFile) }

        // Only the outer bundle is re-signed. Nested frameworks keep their vendor signatures, which load fine
        // because the ad hoc signature carries no hardened-runtime library validation.
        try Shell.run("/usr/bin/codesign", ["--force", "--sign", "-", "--entitlements", entitlementsFile.path, bundle.path])
    }

    static func cloneInfo(_ info: [String: Any], twin: Twin) throws -> [String: Any] {
        var info = info
        info["CFBundleIdentifier"] = twin.cloneBundleIdentifier
        info["CFBundleName"] = twin.name
        info["CFBundleDisplayName"] = twin.name
        info["CFBundleIconFile"] = iconFileName
        info.removeValue(forKey: "CFBundleIconName") // otherwise the asset catalog icon wins over ours
        info.removeValue(forKey: "SUFeedURL") // a copy must not update itself; Twinly rebuilds it instead
        info[recordKey] = try record(of: twin)
        return info
    }

    /// Entitlements for an ad hoc signed copy.
    ///
    /// - Team-bound entitlements (`com.apple.developer.*`, the application identifier, keychain groups)
    ///   need a provisioning profile from the vendor; macOS refuses to launch an ad hoc app that claims them.
    /// - App Sandbox stays on: that is what gives the copy its own container.
    /// - App groups are kept unchanged. Apps such as WeChat derive IPC channel names from them and crash
    ///   when the group is renamed. Each copy still gets its own sandbox container for its data.
    static func cloneEntitlements(_ source: [String: PropertyListValue]) -> [String: PropertyListValue] {
        source.filter { key, _ in
            !key.hasPrefix("com.apple.developer.")
                && key != "com.apple.application-identifier"
                && key != "keychain-access-groups"
        }
    }

    private func writeIcon(for twin: Twin, into resources: URL) throws {
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try BadgeIcon.writeICNS(
            sourceApp: twin.sourceAppURL,
            text: BadgeIcon.badgeText(for: twin.name),
            color: BadgeIcon.badgeColor(for: twin),
            to: resources.appending(path: "\(Self.iconFileName).icns")
        )
    }
}

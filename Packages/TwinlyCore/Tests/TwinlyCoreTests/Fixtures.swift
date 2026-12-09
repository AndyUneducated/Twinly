import Foundation
@testable import TwinlyCore

/// Builds throwaway app bundles in a temporary folder.
struct Fixtures {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "TwinlyTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    var paths: TwinlyPaths {
        TwinlyPaths(
            supportDirectory: root.appending(path: "Support"),
            applicationsDirectory: root.appending(path: "Applications")
        )
    }

    @discardableResult
    func makeApp(
        _ name: String,
        bundleID: String,
        frameworks: [String] = [],
        chromiumFramework: String? = nil,
        vscodeProduct: Bool = false
    ) throws -> URL {
        let app = root.appending(path: "\(name).app")
        let contents = app.appending(path: "Contents")
        try FileManager.default.createDirectory(at: contents.appending(path: "MacOS"), withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleName": name,
            "CFBundleExecutable": name,
            "CFBundleShortVersionString": "1.2.3",
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appending(path: "Info.plist"))
        for framework in frameworks {
            try FileManager.default.createDirectory(
                at: contents.appending(path: "Frameworks/\(framework)"), withIntermediateDirectories: true)
        }
        if let chromiumFramework {
            try FileManager.default.createDirectory(
                at: contents.appending(path: "Frameworks/\(chromiumFramework)/Versions/A/Helpers"),
                withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(
                atPath: contents.appending(path: "Frameworks/\(chromiumFramework)/Versions/Current").path,
                withDestinationPath: "A")
        }
        if vscodeProduct {
            let dir = contents.appending(path: "Resources/app")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(#"{"dataFolderName": ".cursor"}"#.utf8).write(to: dir.appending(path: "product.json"))
        }
        return app
    }

    /// A minimal real app (its executable is a copy of `/usr/bin/true`), ad hoc signed with the given entitlements,
    /// plus a `PlugIns` folder that cloning must strip.
    func makeSignedSandboxedApp(_ name: String, bundleID: String, entitlements: [String: Any]) throws -> URL {
        let app = try makeApp(name, bundleID: bundleID)
        let contents = app.appending(path: "Contents")
        try FileManager.default.copyItem(
            at: URL(filePath: "/usr/bin/true"), to: contents.appending(path: "MacOS/\(name)"))
        let file = root.appending(path: "\(name).entitlements")
        try PropertyListSerialization.data(fromPropertyList: entitlements, format: .xml, options: 0).write(to: file)
        try Shell.run("/usr/bin/codesign", ["--force", "--sign", "-", "--entitlements", file.path, app.path])
        try FileManager.default.createDirectory(
            at: contents.appending(path: "PlugIns"), withIntermediateDirectories: true)
        return app
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: root)
    }
}

extension AppInfo {
    static func sample(
        kind: AppKind,
        name: String = "Sample",
        bundleID: String = "com.example.sample",
        path: String = "/Applications/Sample.app",
        vscode: Bool = false
    ) -> AppInfo {
        let url = URL(filePath: path)
        return AppInfo(
            url: url,
            name: name,
            bundleIdentifier: bundleID,
            version: "1.0",
            executableURL: url.appending(path: "Contents/MacOS/\(name)"),
            kind: kind,
            isVSCodeFamily: vscode
        )
    }
}

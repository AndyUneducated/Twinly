import Foundation
import Security

public enum InspectionError: LocalizedError, Equatable {
    case notAnAppBundle(URL)
    case missingInfoPlist(URL)
    case missingBundleIdentifier(URL)

    public var errorDescription: String? {
        switch self {
        case .notAnAppBundle(let url): "\(url.lastPathComponent) is not an app."
        case .missingInfoPlist(let url): "\(url.lastPathComponent) has no Info.plist."
        case .missingBundleIdentifier(let url): "\(url.lastPathComponent) has no bundle identifier."
        }
    }
}

/// Looks inside an `.app` bundle and classifies it.
public enum AppInspector {
    public static func inspect(_ url: URL) throws -> AppInfo {
        guard url.pathExtension == "app" else { throw InspectionError.notAnAppBundle(url) }
        let contents = url.appending(path: "Contents")
        let plistURL = contents.appending(path: "Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { throw InspectionError.missingInfoPlist(url) }
        guard let bundleID = plist["CFBundleIdentifier"] as? String else {
            throw InspectionError.missingBundleIdentifier(url)
        }

        let name = (plist["CFBundleDisplayName"] as? String)
            ?? (plist["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        let version = (plist["CFBundleShortVersionString"] as? String) ?? (plist["CFBundleVersion"] as? String) ?? "?"
        let executableName = (plist["CFBundleExecutable"] as? String) ?? url.deletingPathExtension().lastPathComponent
        let entitlements = readEntitlements(of: url)

        return AppInfo(
            url: url,
            name: name,
            bundleIdentifier: bundleID,
            version: version,
            executableURL: contents.appending(path: "MacOS").appending(path: executableName),
            kind: classify(bundle: url, entitlements: entitlements),
            isVSCodeFamily: isVSCodeFamily(url),
            entitlements: entitlements
        )
    }

    /// Classification order matters: an Electron app may also be sandboxed (Mac App Store builds),
    /// and `--user-data-dir` is the cleaner option whenever it is available.
    static func classify(bundle url: URL, entitlements: [String: PropertyListValue]) -> AppKind {
        let frameworks = url.appending(path: "Contents/Frameworks")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: frameworks.path)) ?? []

        if names.contains("Electron Framework.framework") { return .electron }

        // Chromium browsers ship "<Product> Framework.framework" with helper apps inside it.
        for name in names where name.hasSuffix(" Framework.framework") {
            let helpers = frameworks.appending(path: name).appending(path: "Versions/Current/Helpers")
            if FileManager.default.fileExists(atPath: helpers.path) { return .chromium }
        }

        if entitlements["com.apple.security.app-sandbox"]?.boolValue == true { return .sandboxed }
        return .native
    }

    static func isVSCodeFamily(_ url: URL) -> Bool {
        let product = url.appending(path: "Contents/Resources/app/product.json")
        guard let data = try? Data(contentsOf: product),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return false }
        return json["dataFolderName"] != nil
    }

    public static func readEntitlements(of url: URL) -> [String: PropertyListValue] {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &staticCode) == errSecSuccess,
              let code = staticCode
        else { return [:] }
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(code, flags, &info) == errSecSuccess,
              let dict = info as? [String: Any],
              let entitlements = dict[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        else { return [:] }
        return PropertyListValue.dictionary(fromAny: entitlements)
    }
}

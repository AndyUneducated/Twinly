import Foundation

/// Exactly what to start for a twin. Pure data, so it is easy to test and to turn into a launcher script.
public struct LaunchPlan: Equatable, Sendable {
    public var appURL: URL
    public var arguments: [String]
    /// Ask Launch Services for a new process even if the app is already running.
    public var createsNewInstance: Bool
    /// The process belonging to this twin runs this executable...
    public var executableURL: URL
    /// ...and, when set, has this exact argument (to tell it apart from the original app).
    public var identifyingArgument: String?

    public init(
        appURL: URL,
        arguments: [String],
        createsNewInstance: Bool,
        executableURL: URL,
        identifyingArgument: String?
    ) {
        self.appURL = appURL
        self.arguments = arguments
        self.createsNewInstance = createsNewInstance
        self.executableURL = executableURL
        self.identifyingArgument = identifyingArgument
    }
}

public enum LaunchPlanError: LocalizedError, Equatable {
    case unsupported(String)
    case sourceMissing(String)

    public var errorDescription: String? {
        switch self {
        case .unsupported(let name): "\(name) can't be isolated by Twinly."
        case .sourceMissing(let app): "\(app) is no longer installed."
        }
    }
}

public enum LaunchPlanner {
    public static func plan(for twin: Twin, paths: TwinlyPaths) throws -> LaunchPlan {
        switch twin.strategy {
        case .dataDirectory:
            let profile = paths.profileDirectory(for: twin)
            let dataArgument = "--user-data-dir=\(profile.path)"
            var arguments = [dataArgument]
            if twin.isVSCodeFamily {
                arguments.append("--extensions-dir=\(profile.appending(path: "extensions").path)")
            }
            return LaunchPlan(
                appURL: twin.sourceAppURL,
                arguments: arguments,
                createsNewInstance: true,
                executableURL: twin.sourceAppURL.appending(path: "Contents/MacOS/\(twin.executableName)"),
                identifyingArgument: dataArgument
            )

        case .bundleClone:
            let clone = paths.appBundle(for: twin)
            return LaunchPlan(
                appURL: clone,
                arguments: [],
                createsNewInstance: false,
                executableURL: clone.appending(path: "Contents/MacOS/\(twin.executableName)"),
                identifyingArgument: nil
            )

        case .unsupported:
            throw LaunchPlanError.unsupported(twin.name)
        }
    }
}

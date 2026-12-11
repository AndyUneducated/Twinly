import Foundation

public struct ShellError: LocalizedError, Equatable {
    public var command: String
    public var status: Int32
    public var output: String

    public var errorDescription: String? {
        switch command {
        case "ditto": "The app couldn't be copied. Check that there is enough free disk space."
        case "codesign": "macOS couldn't sign the copy."
        default: "A system tool (\(command)) failed."
        }
    }

    /// The tool's own output, for diagnosing problems.
    public var details: String {
        "\(command) exited with \(status): \(output.trimmingCharacters(in: .whitespacesAndNewlines))"
    }
}

/// Runs a system tool (`codesign`, `ditto`) and returns its combined output.
enum Shell {
    @discardableResult
    static func run(_ executable: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(filePath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(decoding: data, as: UTF8.self)
        guard process.terminationStatus == 0 else {
            throw ShellError(
                command: URL(filePath: executable).lastPathComponent,
                status: process.terminationStatus,
                output: output
            )
        }
        return output
    }
}

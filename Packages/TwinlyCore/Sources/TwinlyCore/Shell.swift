import Foundation

public struct ShellError: LocalizedError, Equatable {
    public var command: String
    public var status: Int32
    public var output: String

    public var errorDescription: String? {
        "\(command) failed (\(status)): \(output.trimmingCharacters(in: .whitespacesAndNewlines))"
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

import Foundation

/// Persists the list of twins as a small JSON file.
public struct TwinStore: Sendable {
    public var url: URL

    public init(url: URL) {
        self.url = url
    }

    /// The list file could not be read and was moved aside under `backupName`.
    public struct DamagedFile: LocalizedError, Equatable {
        public var backupName: String

        public var errorDescription: String? {
            "The twin list was damaged, so Twinly started a new one. The old file was kept as \(backupName). Your twins' data folders were not touched."
        }
    }

    /// Loads the list. A file that can't be read is renamed instead of being overwritten by the next save,
    /// because it is the only record of which data folder belongs to which twin.
    public func load() throws -> [Twin] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        do {
            return try Self.decoder.decode(File.self, from: Data(contentsOf: url)).twins
        } catch {
            let stamp = Int(Date.now.timeIntervalSince1970)
            let backup = url.deletingLastPathComponent().appending(path: "twins.damaged-\(stamp).json")
            try FileManager.default.moveItem(at: url, to: backup)
            throw DamagedFile(backupName: backup.lastPathComponent)
        }
    }

    public func save(_ twins: [Twin]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try Self.encoder.encode(File(version: 1, twins: twins))
        try data.write(to: url, options: .atomic)
    }

    private struct File: Codable {
        var version: Int
        var twins: [Twin]
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}

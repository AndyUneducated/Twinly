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

    /// The list was written by a later Twinly in a format this one doesn't know. It is left alone.
    public struct NewerFormat: LocalizedError, Equatable {
        public var errorDescription: String? {
            "The twin list was saved by a newer version of Twinly. Update Twinly to use it."
        }
    }

    static let formatVersion = 1

    /// Loads the list. A file that can't be read is renamed instead of being overwritten by the next save,
    /// because it is the only record of which data folder belongs to which twin.
    public func load() throws -> [Twin] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        // Reading comes first and on its own: a file that can't be read right now is not a damaged file.
        let data = try Data(contentsOf: url)
        if let header = try? Self.decoder.decode(Header.self, from: data), header.version > Self.formatVersion {
            throw NewerFormat()
        }
        do {
            return try Self.decoder.decode(File.self, from: data).twins
        } catch {
            let stamp = Int(Date.now.timeIntervalSince1970)
            let backup = url.deletingLastPathComponent().appending(path: "twins.damaged-\(stamp).json")
            try FileManager.default.moveItem(at: url, to: backup)
            throw DamagedFile(backupName: backup.lastPathComponent)
        }
    }

    public func save(_ twins: [Twin]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try Self.fileEncoder.encode(File(version: Self.formatVersion, twins: twins))
        try data.write(to: url, options: .atomic)
    }

    private struct Header: Codable {
        var version: Int
    }

    private struct File: Codable {
        var version: Int
        var twins: [Twin]
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    /// The list file is pretty-printed, so it is easy to read and repair by hand.
    private static let fileEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}

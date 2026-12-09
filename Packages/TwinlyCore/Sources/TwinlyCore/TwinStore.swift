import Foundation

/// Persists the list of twins as a small JSON file.
public struct TwinStore: Sendable {
    public var url: URL

    public init(url: URL) {
        self.url = url
    }

    public func load() throws -> [Twin] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let data = try Data(contentsOf: url)
        return try Self.decoder.decode(File.self, from: data).twins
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

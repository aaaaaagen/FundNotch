import Foundation

enum PersistenceStore {
    static func load<T: Decodable>(
        _ type: T.Type,
        from url: URL,
        dateDecodingStrategy: JSONDecoder.DateDecodingStrategy? = nil
    ) throws -> T {
        let decoder = JSONDecoder()
        if let dateDecodingStrategy {
            decoder.dateDecodingStrategy = dateDecodingStrategy
        }
        return try decoder.decode(type, from: Data(contentsOf: url))
    }

    static func save<T: Encodable>(
        _ value: T,
        to url: URL,
        dateEncodingStrategy: JSONEncoder.DateEncodingStrategy? = nil
    ) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let dateEncodingStrategy {
            encoder.dateEncodingStrategy = dateEncodingStrategy
        }
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}

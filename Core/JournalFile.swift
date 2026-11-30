import Foundation
import FriendStoreModels

// Access is serialized by OperationRunner. Each write replaces one complete snapshot.
struct JournalFile {
    static let limit = 200
    let directory: URL
    private var url: URL { directory.appendingPathComponent("journal.json") }

    func read() throws -> [RunRecord] {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([RunRecord].self, from: data)
    }

    func save(_ records: [RunRecord]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Self.encode(records).write(to: url, options: .atomic)
    }

    static func encode(_ records: [RunRecord]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(records)
    }
}

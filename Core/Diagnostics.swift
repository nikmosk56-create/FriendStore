import Foundation
import FriendStoreModels
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum ProbeError: LocalizedError {
    case roundTrip, storageMismatch, invalidResponse, httpStatus(Int), deadline

    var errorDescription: String? {
        switch self {
        case .roundTrip: "Данные изменились после преобразования в JSON."
        case .storageMismatch: "Содержимое прочитанного файла отличается от записанного."
        case .invalidResponse: "Сервер вернул некорректный ответ или перенаправление."
        case .httpStatus(let status): "Сервер вернул HTTP \(status)."
        case .deadline: "Истёк срок выполнения операции."
        }
    }
}

enum Diagnostics {
    static let endpoint = URL(string: "https://example.com/")!

    static func perform(_ kind: OperationKind, in directory: URL) async throws -> String {
        try Task.checkCancellation()
        switch kind {
        case .control:
            let sample = Array(0..<256)
            let encoded = try JSONEncoder().encode(sample)
            guard try JSONDecoder().decode([Int].self, from: encoded) == sample else {
                throw ProbeError.roundTrip
            }
            return "Все 256 значений совпали после записи и чтения JSON в памяти."
        case .storage:
            return try checkStorage(in: directory)
        case .https:
            return try await checkHTTPS()
        }
    }

    private static func checkStorage(in directory: URL) throws -> String {
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        // Only one probe runs at a time. Reuse its private path after a process termination.
        let file = directory.appendingPathComponent("storage-probe.tmp")
        let bytes = Data(UUID().uuidString.utf8)
        try bytes.write(to: file, options: .atomic)
        do {
            guard try Data(contentsOf: file) == bytes else { throw ProbeError.storageMismatch }
        } catch {
            try? files.removeItem(at: file)
            throw error
        }
        try files.removeItem(at: file)
        return "Файл записан, прочитан без изменений и удалён."
    }

    static func checkHTTPS(session: URLSession? = nil) async throws -> String {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 8
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        let client = session ?? URLSession(configuration: configuration)
        defer { if session == nil { client.invalidateAndCancel() } }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "HEAD"
        let (_, response) = try await client.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == endpoint else {
            throw ProbeError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else { throw ProbeError.httpStatus(http.statusCode) }
        return "example.com ответил HTTP \(http.statusCode)."
    }
}

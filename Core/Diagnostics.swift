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

    static func perform(_ stage: ProbeStage, runID: UUID, in directory: URL) async throws -> StageResult {
        try Task.checkCancellation()
        let files = FileManager.default
        let file = probeFile(in: directory)
        let bytes = Data(runID.uuidString.utf8)
        switch stage {
        case .control:
            let sample = Array(0..<256)
            let encoded = try JSONEncoder().encode(sample)
            guard try JSONDecoder().decode([Int].self, from: encoded) == sample else {
                throw ProbeError.roundTrip
            }
            return StageResult(.success, "Все 256 значений совпали после записи и чтения JSON в памяти.")
        case .protectedData:
            return await SystemDiagnostics.protectedData()
        case .fileWrite:
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            try bytes.write(to: file, options: .atomic)
            let detail = "В контейнер приложения записано \(bytes.count) байт."
            #if os(iOS)
            let attributes = try? files.attributesOfItem(atPath: file.path)
            let protection = attributes?[.protectionKey]
            if let name = (protection as? FileProtectionType)?.rawValue ?? protection as? String {
                var result = StageResult(.success, "\(detail) Класс защиты — \(name).")
                result.fileProtectionClass = name
                return result
            }
            #endif
            return StageResult(.success, detail)
        case .fileRead:
            guard try Data(contentsOf: file) == bytes else { throw ProbeError.storageMismatch }
            return StageResult(.success, "Прочитаны и сверены все \(bytes.count) байт этого запуска.")
        case .fileDelete:
            try files.removeItem(at: file)
            return StageResult(.success, "Пробный файл удалён.")
        case .networkPath:
            return try await SystemDiagnostics.networkPath()
        case .https:
            return try await checkHTTPS()
        }
    }

    static func probeFile(in directory: URL) -> URL {
        directory.appendingPathComponent("storage-probe.tmp")
    }

    static func checkHTTPS(session: URLSession? = nil) async throws -> StageResult {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 8
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        #if os(iOS)
        configuration.waitsForConnectivity = false
        #endif
        let client = session ?? URLSession(configuration: configuration)
        defer { if session == nil { client.invalidateAndCancel() } }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "HEAD"
        let (_, response) = try await client.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == endpoint else {
            throw ProbeError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else { throw ProbeError.httpStatus(http.statusCode) }
        var result = StageResult(.success, "example.com ответил HTTP \(http.statusCode).")
        result.httpStatus = http.statusCode
        return result
    }
}

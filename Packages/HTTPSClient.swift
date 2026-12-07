import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum PackageError: LocalizedError, Equatable {
    case insecureURL, tooLarge, size, checksum, identity, unavailable
    case http(Int)
    public var errorDescription: String? {
        switch self {
        case .insecureURL: "Требуется HTTPS-адрес без встроенных учётных данных."
        case .tooLarge: "Ответ превысил допустимый размер."
        case .size: "Размер IPA не совпадает с опубликованным."
        case .checksum: "SHA-256 отсутствует или не совпадает с опубликованным."
        case .identity: "Bundle ID или версия IPA не соответствуют выбранному обновлению."
        case .unavailable: "Файл отсутствует в кэше. Загрузите его ещё раз."
        case let .http(code): "Сервер вернул HTTP \(code)."
        }
    }
}

public protocol HTTPSFetching: Sendable {
    func fetch(_ url: URL, limit: Int, into file: URL?, timeout: TimeInterval) async throws -> Data
}

public struct HTTPSClient: HTTPSFetching {
    private let protocolClasses: [AnyClass]?
    public init() { protocolClasses = nil }
    init(protocolClasses: [AnyClass]) { self.protocolClasses = protocolClasses }
    public static func permitted(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.isEmpty == false &&
        url.user == nil && url.password == nil && url.fragment == nil
    }

    public func fetch(_ url: URL, limit: Int, into file: URL?, timeout: TimeInterval) async throws -> Data {
        guard Self.permitted(url) else { throw PackageError.insecureURL }
        let transfer = try Transfer(limit: limit, file: file)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { transfer.start(url, timeout: timeout, protocolClasses: protocolClasses, continuation: $0) }
        } onCancel: { transfer.cancel() }
    }
}

// A private, serial delegate queue owns the body and file. The calling task may cancel from any thread.
private final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionDataTask?
    private var cancelled = false
    private var continuation: CheckedContinuation<Data, Error>?
    private let limit: Int
    private let file: FileHandle?
    private var received = 0
    private var redirects = 0
    private var body = Data()
    private var failure: Error?

    init(limit: Int, file url: URL?) throws {
        self.limit = limit
        file = try url.map { try FileHandle(forWritingTo: $0) }
    }

    func start(_ url: URL, timeout: TimeInterval, protocolClasses: [AnyClass]?, continuation: CheckedContinuation<Data, Error>) {
        let configuration = URLSessionConfiguration.ephemeral
        if let protocolClasses { configuration.protocolClasses = protocolClasses }
        configuration.httpAdditionalHeaders = ["User-Agent": "FriendStoreCore/0.0.6"]
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = min(timeout, 20)
        configuration.timeoutIntervalForResource = timeout
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        let task = session.dataTask(with: url)
        lock.lock()
        self.continuation = continuation
        self.task = task
        let stop = cancelled
        lock.unlock()
        task.resume()
        if stop { task.cancel() }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let task = task
        lock.unlock()
        task?.cancel()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        redirects += 1
        guard redirects <= 6, let url = request.url, HTTPSClient.permitted(url) else {
            failure = PackageError.insecureURL
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if failure == nil {
            guard let http = response as? HTTPURLResponse, let url = http.url, HTTPSClient.permitted(url) else {
                failure = PackageError.insecureURL
                completionHandler(.cancel)
                return
            }
            if http.statusCode != 200 { failure = PackageError.http(http.statusCode) }
            else if response.expectedContentLength > Int64(limit) { failure = PackageError.tooLarge }
        }
        completionHandler(failure == nil ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        do {
            guard data.count <= limit - received else { throw PackageError.tooLarge }
            received += data.count
            if let file { try file.write(contentsOf: data) }
            else { body.append(data) }
        } catch { failure = error; dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        do { try file?.close() } catch { failure = failure ?? error }
        lock.lock()
        let result = continuation
        continuation = nil
        self.task = nil
        let stop = cancelled
        lock.unlock()
        session.finishTasksAndInvalidate()
        if stop { result?.resume(throwing: CancellationError()) }
        else if let issue = failure ?? error { result?.resume(throwing: issue) }
        else { result?.resume(returning: body) }
    }
}

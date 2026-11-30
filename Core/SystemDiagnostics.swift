import Foundation
import FriendStoreModels
#if os(iOS)
import Network
import UIKit
#endif

enum SystemDiagnostics {
    @MainActor
    static func protectedData() -> StageResult {
        #if os(iOS)
        let available = UIApplication.shared.isProtectedDataAvailable
        var result = StageResult(.success, available ? "iOS сообщает, что защищённые данные доступны." :
                                    "iOS сообщает, что защищённые данные недоступны.")
        result.protectedDataAvailable = available
        return result
        #else
        return StageResult(.skipped, "Состояние защищённых данных измеряется на iOS.")
        #endif
    }

    static func networkPath() async throws -> StageResult {
        #if os(iOS)
        async let general = firstSample(wifiOnly: false)
        async let wifi = firstSample(wifiOnly: true)
        let (defaultPath, wifiPath) = try await (general, wifi)
        try Task.checkCancellation()
        return describe(defaultPath: defaultPath, wifiPath: wifiPath)
        #else
        return StageResult(.skipped, "Сетевой путь измеряется на iOS.")
        #endif
    }

    static func describe(defaultPath: PathSample?, wifiPath: PathSample?) -> StageResult {
        let status = defaultPath?.status.title ?? "нет замера"
        let wifi = wifiPath?.status.title ?? "нет замера"
        let interfaces = defaultPath?.interfaces.joined(separator: ", ") ?? ""
        var detail = "Основной путь — \(status). Путь через Wi-Fi — \(wifi)."
        if !interfaces.isEmpty { detail += " Интерфейсы основного пути — \(interfaces)." }
        if defaultPath?.isExpensive == true { detail += " iOS считает соединение дорогостоящим." }
        if defaultPath?.isConstrained == true { detail += " Включена экономия данных." }
        var result = StageResult(defaultPath == nil || wifiPath == nil ? .timedOut : .success, detail)
        result.defaultPath = defaultPath
        result.wifiPath = wifiPath
        return result
    }

    #if os(iOS)
    private static func firstSample(wifiOnly: Bool) async throws -> PathSample? {
        let monitor = wifiOnly ? NWPathMonitor(requiredInterfaceType: .wifi) : NWPathMonitor()
        let (stream, continuation) = AsyncStream<PathSample>.makeStream(bufferingPolicy: .bufferingOldest(1))
        monitor.pathUpdateHandler = { path in
            let status: PathSample.Status
            switch path.status {
            case .satisfied: status = .satisfied
            case .unsatisfied: status = .unsatisfied
            case .requiresConnection: status = .requiresConnection
            @unknown default: status = .unknown
            }
            let types: [(NWInterface.InterfaceType, String)] = [
                (.wifi, "Wi-Fi"), (.cellular, "Cellular"), (.wiredEthernet, "Ethernet"),
                (.loopback, "Loopback"), (.other, "Other")
            ]
            let interfaces = types.compactMap { path.usesInterfaceType($0.0) ? $0.1 : nil }
            continuation.yield(PathSample(status: status, interfaces: interfaces,
                                          isExpensive: path.isExpensive, isConstrained: path.isConstrained))
            continuation.finish()
        }
        monitor.start(queue: DispatchQueue(label: "org.friendstore.path-sample"))
        defer {
            monitor.cancel()
            continuation.finish()
        }
        // A missing callback must leave time for the independent HTTPS request.
        return try await withThrowingTaskGroup(of: PathSample?.self) { group in
            defer { group.cancelAll() }
            group.addTask {
                var iterator = stream.makeAsyncIterator()
                return await iterator.next()
            }
            group.addTask {
                try await Task.sleep(for: .seconds(1))
                return nil
            }
            return try await group.next() ?? nil
        }
    }
    #endif
}

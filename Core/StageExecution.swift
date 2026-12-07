import Foundation
import FriendStoreModels

extension OperationKind {
    var plan: [ProbeStage] {
        let storage: [ProbeStage] = [.protectedData, .fileWrite, .fileRead, .fileDelete]
        let network: [ProbeStage] = [.networkPath, .https]
        switch self {
        case .control: return [.control]
        case .storage: return storage
        case .https: return network
        case .combined: return storage + network
        case .ownProfile, .registry, .updateCheck, .packageDownload, .packageDelivery: return []
        }
    }
}

extension Duration {
    var elapsedMilliseconds: Double {
        Double(components.seconds) * 1_000 + Double(components.attoseconds) / 1e15
    }
}

typealias ProbeWork = @Sendable (ProbeStage, UUID) async throws -> StageResult

enum StageExecution {
    static func stopReason(at deadline: ContinuousClock.Instant) -> StageResult? {
        if Task.isCancelled { return StageResult(.cancelled, "Выполнение отменено.") }
        if ContinuousClock.now >= deadline { return StageResult(.timedOut, ProbeError.deadline.localizedDescription) }
        return nil
    }

    static func measure(_ pending: StageRecord, runID: UUID, until deadline: ContinuousClock.Instant,
                        work: @escaping ProbeWork) async -> StageRecord {
        var measured = pending
        let start = ContinuousClock.now
        do {
            let reading = try await withThrowingTaskGroup(of: StageResult.self) { group in
                defer { group.cancelAll() }
                group.addTask {
                    try Task.checkCancellation()
                    guard ContinuousClock.now < deadline else { throw ProbeError.deadline }
                    return try await work(pending.stage, runID)
                }
                group.addTask {
                    try await ContinuousClock().sleep(until: deadline)
                    throw ProbeError.deadline
                }
                guard let first = try await group.next() else { throw CancellationError() }
                return first
            }
            measured.result = stopReason(at: deadline) ?? reading
        } catch {
            measured.result = failure(error)
        }
        measured.durationMilliseconds = start.duration(to: .now).elapsedMilliseconds
        return measured
    }

    private static func failure(_ error: Error) -> StageResult {
        if Task.isCancelled || error is CancellationError {
            return StageResult(.cancelled, "Выполнение отменено.")
        }
        if case ProbeError.deadline = error { return StageResult(.timedOut, error.localizedDescription) }
        if case ProbeError.httpStatus(let code) = error {
            var result = StageResult(.failure, error.localizedDescription)
            result.httpStatus = code
            return result
        }
        guard let networkError = error as? URLError else { return StageResult(.failure, error.localizedDescription) }
        var result: StageResult
        switch networkError.code {
        case .cancelled: result = StageResult(.cancelled, "Сетевой запрос отменён.")
        case .timedOut: result = StageResult(.timedOut, "Сервер не ответил вовремя.")
        case .notConnectedToInternet: result = StageResult(.failure, "Нет подключения к интернету.")
        case .networkConnectionLost: result = StageResult(.failure, "Соединение прервано.")
        default: result = StageResult(.failure, networkError.localizedDescription)
        }
        result.urlErrorCode = networkError.errorCode
        return result
    }
}

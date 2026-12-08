import Foundation
import FriendStoreModels

public enum JournalError: LocalizedError {
    case active, missingRecord, unsupportedOperation
    case read(String), write(String)

    public var errorDescription: String? {
        switch self {
        case .active: "Дождитесь завершения операции перед очисткой журнала."
        case .unsupportedOperation: "Для этой операции требуется исполнитель проверки профиля."
        case .missingRecord: "В журнале отсутствует запись о начале операции."
        case .read(let reason): "Не удалось прочитать журнал. \(reason)"
        case .write(let reason): "Не удалось записать журнал. \(reason)"
        }
    }
}

public actor OperationRunner {
    #if os(iOS)
    public static let shared = OperationRunner(
        directory: URL.applicationSupportDirectory.appendingPathComponent("FriendStoreCore", isDirectory: true)
    )
    #endif
    public static let journalChanged = Notification.Name("FriendStoreCore.journalChanged")

    private let file: JournalFile
    private var activeChecks: Set<UUID> = []

    init(directory: URL) {
        file = JournalFile(directory: directory)
    }

    public func records() throws -> [RunRecord] {
        var records: [RunRecord]
        do { records = try file.read() } catch { throw JournalError.read(error.localizedDescription) }
        var recovered = false
        for index in records.indices where records[index].outcome == .running && !activeChecks.contains(records[index].id) {
            records[index].outcome = .interrupted
            records[index].detail = "Начало сохранено, итог отсутствует. Причина и длительность неизвестны."
            if var stages = records[index].stages, let active = stages.firstIndex(where: { $0.result.outcome == .running }) {
                stages[active].result = StageResult(.interrupted, "Итог этапа не сохранён.")
                records[index].stages = stages
            }
            recovered = true
        }
        if recovered { try save(records) }
        return records
    }

    public func export(workflowsOnly: Bool = false) throws -> Data {
        let rows = try records()
        return try JournalFile.encode(workflowsOnly ? rows.filter { $0.kind.isWorkflow } : rows)
    }

    public func clear() throws {
        guard activeChecks.isEmpty else { throw JournalError.active }
        try save([])
    }

    public func check<Value: Sendable>(_ kind: OperationKind, source: LaunchSource, entryID: UUID? = nil,
                                       operation: @Sendable () async throws -> (Value, StageResult)) async throws -> Value {
        var record = RunRecord(kind: kind, source: source)
        record.registryEntryID = entryID
        var history = try records()
        let start = ContinuousClock.now
        try insert(record, into: &history)
        activeChecks.insert(record.id)
        defer { activeChecks.remove(record.id) }
        let result: Result<(Value, StageResult), Error>
        do {
            try Task.checkCancellation()
            result = .success(try await operation())
        } catch { result = .failure(error) }
        switch result {
        case .success((_, let stage)):
            record.outcome = stage.outcome
            record.detail = stage.detail
        case .failure(let error):
            record.outcome = error is CancellationError ? .cancelled : .failure
            record.detail = error.localizedDescription
        }
        record.finishedAt = Date()
        record.durationMilliseconds = start.duration(to: .now).elapsedMilliseconds
        try replace(record)
        return try result.get().0
    }

    private func replace(_ record: RunRecord) throws {
        // A concurrent caller may have inserted a busy record during a probe.
        var history = try records()
        guard let index = history.firstIndex(where: { $0.id == record.id }) else { throw JournalError.missingRecord }
        history[index] = record
        try save(history)
    }

    private func insert(_ record: RunRecord, into history: inout [RunRecord]) throws {
        history.insert(record, at: 0)
        if history.count > JournalFile.limit, let oldest = history.lastIndex(where: { $0.outcome != .running }) {
            history.remove(at: oldest)
        }
        try save(history)
    }

    private func save(_ records: [RunRecord]) throws {
        do { try file.save(records) } catch { throw JournalError.write(error.localizedDescription) }
        NotificationCenter.default.post(name: Self.journalChanged, object: nil)
    }
}

private extension Duration {
    var elapsedMilliseconds: Double { Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15 }
}

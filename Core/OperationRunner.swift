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
    private let budget: Duration
    private let work: ProbeWork
    private var activeID: UUID?
    private var activeChecks: Set<UUID> = []

    init(directory: URL, budget: Duration = .seconds(8), work: ProbeWork? = nil) {
        file = JournalFile(directory: directory)
        self.budget = budget
        self.work = work ?? { try await Diagnostics.perform($0, runID: $1, in: directory) }
    }

    public func records() throws -> [RunRecord] {
        var records: [RunRecord]
        do { records = try file.read() } catch { throw JournalError.read(error.localizedDescription) }
        var recovered = false
        for index in records.indices where records[index].outcome == .running && records[index].id != activeID && !activeChecks.contains(records[index].id) {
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

    public func export() throws -> Data { try JournalFile.encode(records()) }

    public func clear() throws {
        guard activeID == nil, activeChecks.isEmpty else { throw JournalError.active }
        try save([])
    }

    public func run(_ kind: OperationKind, source: LaunchSource) async throws -> RunRecord {
        guard !kind.plan.isEmpty else { throw JournalError.unsupportedOperation }
        var history = try records()
        var record = RunRecord(kind: kind, source: source)
        if activeID != nil {
            record.outcome = .busy
            record.detail = "Другой тест уже выполняется."
            record.finishedAt = record.startedAt
            record.durationMilliseconds = 0
            try insert(record, into: &history)
            return record
        }

        let clock = ContinuousClock()
        let start = clock.now
        try insert(record, into: &history)
        activeID = record.id
        var cleanupNeeded = false
        defer {
            if cleanupNeeded { try? FileManager.default.removeItem(at: Diagnostics.probeFile(in: file.directory)) }
            activeID = nil
        }

        let deadline = start.advanced(by: budget)
        var stages: [StageRecord] = []
        var wroteFile = false
        var stopped: StageResult?
        for stage in kind.plan {
            stopped = stopped ?? StageExecution.stopReason(at: deadline)
            var skipReason = stopped?.detail
            if skipReason == nil, (stage == .fileRead || stage == .fileDelete) && !wroteFile {
                skipReason = "Запись пробного файла не завершилась."
            }
            if let skipReason {
                stages.append(StageRecord(stage: stage, startedAt: nil, result: StageResult(.skipped, skipReason)))
                continue
            }

            let pending = StageRecord(stage: stage, startedAt: Date(), result: StageResult(.running, "Этап начат."))
            // Persist completed stages together with the next start before yielding.
            record.stages = stages + [pending]
            try replace(record)
            if stage == .fileWrite { cleanupNeeded = true }
            let measured = await StageExecution.measure(pending, runID: record.id, until: deadline, work: work)
            stages.append(measured)
            if stage == .fileWrite { wroteFile = measured.result.outcome == .success }
            if stage == .fileDelete && measured.result.outcome == .success { cleanupNeeded = false }
            if measured.result.outcome == .cancelled { stopped = measured.result }
        }

        record.stages = stages
        let failed = stages.first { [.failure, .timedOut, .cancelled].contains($0.result.outcome) }
        if let stopped {
            record.outcome = stopped.outcome
            record.detail = stopped.detail
        } else if let failed {
            record.outcome = failed.result.outcome
            record.detail = "\(failed.stage.title). \(failed.result.detail)"
        } else {
            record.outcome = .success
            switch kind {
            case .control, .https: record.detail = stages.last?.result.detail ?? ""
            case .storage: record.detail = "Файл записан, прочитан без изменений и удалён."
            case .ownProfile, .registry, .updateCheck, .packageDownload, .packageDelivery: throw JournalError.unsupportedOperation
            case .combined: record.detail = "Файловая и сетевая проверки завершены. Подробности сохранены по этапам."
            }
        }
        record.finishedAt = Date()
        record.durationMilliseconds = start.duration(to: clock.now).elapsedMilliseconds
        try replace(record)
        return record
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

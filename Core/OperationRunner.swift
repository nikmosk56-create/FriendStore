import Foundation
import FriendStoreModels

public enum JournalError: LocalizedError {
    case active, missingRecord
    case read(String), write(String)

    public var errorDescription: String? {
        switch self {
        case .active: "Дождитесь завершения операции перед очисткой журнала."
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

    typealias Work = @Sendable (OperationKind) async throws -> String
    private let file: JournalFile
    private let budget: Duration
    private let work: Work
    private var activeID: UUID?

    init(directory: URL, budget: Duration = .seconds(8), work: Work? = nil) {
        file = JournalFile(directory: directory)
        self.budget = budget
        self.work = work ?? { try await Diagnostics.perform($0, in: directory) }
    }

    public func records() throws -> [RunRecord] {
        var records: [RunRecord]
        do { records = try file.read() } catch { throw JournalError.read(error.localizedDescription) }
        var recovered = false
        for index in records.indices where records[index].outcome == .running && records[index].id != activeID {
            records[index].outcome = .interrupted
            records[index].detail = "Начало сохранено, итог отсутствует. Причина и длительность неизвестны."
            recovered = true
        }
        if recovered { try save(records) }
        return records
    }

    public func export() throws -> Data { try JournalFile.encode(records()) }

    public func clear() throws {
        guard activeID == nil else { throw JournalError.active }
        try save([])
    }

    public func run(_ kind: OperationKind, source: LaunchSource) async throws -> RunRecord {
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
        defer { activeID = nil }

        do {
            let deadline = start.advanced(by: budget)
            record.detail = try await Self.perform(kind, work: work, until: deadline)
            try Task.checkCancellation()
            guard clock.now < deadline else { throw ProbeError.deadline }
            record.outcome = .success
        } catch {
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                record.outcome = .cancelled
                record.detail = "Выполнение отменено."
            } else if case ProbeError.deadline = error {
                record.outcome = .timedOut
                record.detail = error.localizedDescription
            } else if (error as? URLError)?.code == .timedOut {
                record.outcome = .timedOut
                record.detail = "Сервер не ответил вовремя."
            } else {
                record.outcome = .failure
                record.detail = error.localizedDescription
            }
        }

        record.finishedAt = Date()
        let elapsed = start.duration(to: clock.now).components
        record.durationMilliseconds = Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15

        // Another caller may have logged a busy result while work was suspended.
        history = try records()
        guard let index = history.firstIndex(where: { $0.id == record.id }) else { throw JournalError.missingRecord }
        history[index] = record
        try save(history)
        return record
    }

    private static func perform(_ kind: OperationKind, work: @escaping Work,
                                until deadline: ContinuousClock.Instant) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            defer { group.cancelAll() }
            group.addTask {
                try Task.checkCancellation()
                return try await work(kind)
            }
            group.addTask {
                try await ContinuousClock().sleep(until: deadline)
                throw ProbeError.deadline
            }
            // The group always contains the probe and its deadline.
            guard let first = try await group.next() else { throw CancellationError() }
            return first
        }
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

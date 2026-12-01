import Foundation
import XCTest
import FriendStoreModels
@testable import FriendStoreKit

final class OperationRunnerTests: XCTestCase {
    private var directory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    func testControlStorageReopenExportAndClear() async throws {
        let root = directory
        defer { try? FileManager.default.removeItem(at: root) }
        let runner = OperationRunner(directory: root)
        let control = try await runner.run(.control, source: .appIntent)
        let storage = try await runner.run(.storage, source: .application)
        XCTAssertEqual(control.outcome, .success)
        XCTAssertEqual(storage.outcome, .success)
        XCTAssertEqual(storage.kind, .storage)
        XCTAssertNotNil(storage.finishedAt)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(storage.durationMilliseconds), 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["journal.json"])

        let reopened = OperationRunner(directory: root)
        let data = try await reopened.export()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let records = try decoder.decode([RunRecord].self, from: data)
        XCTAssertEqual(records.map(\.id), [storage.id, control.id])
        XCTAssertEqual(records.map(\.source), [.application, .appIntent])
        try await reopened.clear()
        let afterClear = try await reopened.records()
        XCTAssertTrue(afterClear.isEmpty)
    }

    func testOverlappingRunAndClearWhileActive() async throws {
        let root = directory
        defer { try? FileManager.default.removeItem(at: root) }
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        let runner = OperationRunner(directory: root) { _, _ in
            entered.continuation.finish()
            for await _ in release.stream {}
            return StageResult(.success, "Готово")
        }
        let first = Task { try await runner.run(.control, source: .appIntent) }
        for await _ in entered.stream {}
        defer { release.continuation.finish() }
        let pending = try await runner.records()
        XCTAssertEqual(pending.map(\.outcome), [.running])
        let second = try await runner.run(.control, source: .application)
        XCTAssertEqual(second.outcome, .busy)
        do {
            try await runner.clear()
            XCTFail("Очистка во время операции должна вернуть ошибку")
        } catch JournalError.active {}
        release.continuation.finish()
        let completed = try await first.value
        let records = try await runner.records()
        XCTAssertEqual(completed.outcome, .success)
        XCTAssertEqual(records.map(\.id), [second.id, completed.id])
        XCTAssertEqual(records.map(\.outcome), [.busy, .success])
    }

    func testUnfinishedRunSurvivesRelaunchWithUnknownDuration() async throws {
        let root = directory
        defer { try? FileManager.default.removeItem(at: root) }
        let pending = RunRecord(kind: .control, source: .appIntent)
        try JournalFile(directory: root).save([pending])
        let runner = OperationRunner(directory: root)
        let records = try await runner.records()
        let recovered = try XCTUnwrap(records.first)
        XCTAssertEqual(recovered.id, pending.id)
        XCTAssertEqual(recovered.outcome, .interrupted)
        XCTAssertNil(recovered.durationMilliseconds)
        XCTAssertNil(recovered.finishedAt)
        XCTAssertEqual(try JournalFile(directory: root).read().first?.outcome, .interrupted)
    }

    func testDamagedJournalIsPreservedUntilExplicitClear() async throws {
        let root = directory
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("journal.json")
        let damaged = Data("{".utf8)
        try damaged.write(to: file)
        let runner = OperationRunner(directory: root)
        do {
            _ = try await runner.run(.storage, source: .application)
            XCTFail("Нечитаемый журнал должен вернуть ошибку")
        } catch JournalError.read {}
        XCTAssertEqual(try Data(contentsOf: file), damaged)
        try await runner.clear()
        let records = try await runner.records()
        XCTAssertTrue(records.isEmpty)
    }

    func testWriteFailureDoesNotReportSuccess() async throws {
        let root = directory
        defer { try? FileManager.default.removeItem(at: root) }
        try Data().write(to: root)
        let runner = OperationRunner(directory: root)
        do {
            _ = try await runner.run(.control, source: .appIntent)
            XCTFail("Путь занят файлом")
        } catch is JournalError {}
    }

    func testNewRunEvictsOnlyTheOldestRecordAtCapacity() async throws {
        let root = directory
        defer { try? FileManager.default.removeItem(at: root) }
        let previous = (0..<JournalFile.limit).map { _ in
            var record = RunRecord(kind: .control, source: .application)
            record.outcome = .success
            return record
        }
        try JournalFile(directory: root).save(previous)
        let runner = OperationRunner(directory: root)
        let fresh = try await runner.run(.control, source: .appIntent)
        let records = try await runner.records()
        XCTAssertEqual(records.map(\.id), [fresh.id] + previous.dropLast().map(\.id))
    }

    func testProbeFailureAndTimeoutAreRecorded() async throws {
        let root = directory
        defer { try? FileManager.default.removeItem(at: root) }
        let runner = OperationRunner(directory: root, budget: .milliseconds(150)) { stage, _ in
            if stage == .fileWrite { throw CocoaError(.fileWriteOutOfSpace) }
            if stage == .https { try await Task.sleep(for: .seconds(10)) }
            return StageResult(.success, "Готово")
        }
        let failure = try await runner.run(.storage, source: .application)
        let timeout = try await runner.run(.https, source: .application)
        XCTAssertEqual(failure.outcome, .failure)
        XCTAssertEqual(timeout.outcome, .timedOut)
        let records = try await runner.records()
        XCTAssertEqual(records.map(\.outcome), [.timedOut, .failure])
    }

    func testCancellationReleasesRunner() async throws {
        let root = directory
        defer { try? FileManager.default.removeItem(at: root) }
        let entered = AsyncStream<Void>.makeStream()
        let runner = OperationRunner(directory: root) { stage, _ in
            if stage == .https {
                entered.continuation.finish()
                try await Task.sleep(for: .seconds(10))
            }
            return StageResult(.success, "Готово")
        }
        let task = Task { try await runner.run(.https, source: .application) }
        for await _ in entered.stream {}
        task.cancel()
        let cancelled = try await task.value
        let next = try await runner.run(.control, source: .appIntent)
        XCTAssertEqual(cancelled.outcome, .cancelled)
        XCTAssertEqual(cancelled.stages?.map(\.stage), [.networkPath, .https])
        XCTAssertEqual(cancelled.stages?.last?.result.outcome, .cancelled)
        XCTAssertEqual(next.outcome, .success)
    }
}

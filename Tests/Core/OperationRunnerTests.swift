import Foundation
import XCTest
import FriendStoreModels
@testable import FriendStoreKit

final class OperationRunnerTests: XCTestCase {
    private var directory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    private func record(_ runner: OperationRunner) async throws -> RunRecord {
        try await runner.check(.registry, source: .application) { ((), StageResult(.success, "Готово")) }
        let rows = try await runner.records()
        return try XCTUnwrap(rows.first)
    }

    func testReopenExportAndClear() async throws {
        let root = directory
        defer { try? FileManager.default.removeItem(at: root) }
        let saved = try await record(OperationRunner(directory: root))
        let reopened = OperationRunner(directory: root)
        let bytes = try await reopened.export()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode([RunRecord].self, from: bytes).first?.id, saved.id)
        try await reopened.clear()
        let rows = try await reopened.records()
        XCTAssertTrue(rows.isEmpty)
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
            _ = try await record(runner)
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
            _ = try await record(runner)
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
        let fresh = try await record(runner)
        let records = try await runner.records()
        XCTAssertEqual(records.map(\.id), [fresh.id] + previous.dropLast().map(\.id))
    }

}

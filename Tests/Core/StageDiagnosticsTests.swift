import Foundation
import FriendStoreModels
import XCTest
@testable import FriendStoreKit

final class StageDiagnosticsTests: XCTestCase {
    private var directory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    func testLegacyJournalCanBeExtendedAndExported() async throws {
        let root = directory
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let old = """
        [{"id":"1BC260AC-DAD4-4D37-B0FF-21A92B1D0B4B","kind":"control","source":"appIntent",
          "startedAt":"2026-11-30T09:00:00Z","finishedAt":"2026-11-30T09:00:00Z",
          "durationMilliseconds":2.75,"outcome":"success","detail":"0.0.1"}]
        """
        try Data(old.utf8).write(to: root.appendingPathComponent("journal.json"))
        let runner = OperationRunner(directory: root)
        let fresh = try await runner.run(.storage, source: .application)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try await runner.export()
        let records = try decoder.decode([RunRecord].self, from: data)
        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(records.first?.id, fresh.id)
        XCTAssertEqual(records.first?.stages?.map(\.stage), [.protectedData, .fileWrite, .fileRead, .fileDelete])
        XCTAssertEqual(records.last?.detail, "0.0.1")
        XCTAssertEqual(records.last?.durationMilliseconds, 2.75)
        XCTAssertNil(records.last?.stages)
    }

    func testCombinedMeasuresStagesAndKeepsObservationsWithOfflineFailure() async throws {
        let root = directory
        defer { try? FileManager.default.removeItem(at: root) }
        let offline = PathSample(status: .unsatisfied, interfaces: [], isExpensive: false, isConstrained: false)
        let runner = OperationRunner(directory: root) { stage, id in
            switch stage {
            case .protectedData:
                var reading = StageResult(.success, "Замер получен")
                reading.protectedDataAvailable = false
                return reading
            case .networkPath: return SystemDiagnostics.describe(defaultPath: offline, wifiPath: offline)
            case .https:
                try await Task.sleep(for: .milliseconds(10))
                throw URLError(.notConnectedToInternet)
            default: return try await Diagnostics.perform(stage, runID: id, in: root)
            }
        }
        let record = try await runner.run(.combined, source: .appIntent)
        let records = try await OperationRunner(directory: root).records()
        let stages = try XCTUnwrap(records.first?.stages)
        XCTAssertEqual(record.outcome, .failure)
        XCTAssertEqual(stages.map(\.stage), [.protectedData, .fileWrite, .fileRead, .fileDelete, .networkPath, .https])
        XCTAssertTrue(stages.dropLast().allSatisfy { $0.result.outcome == .success })
        XCTAssertEqual(stages.first?.result.protectedDataAvailable, false)
        XCTAssertEqual(stages[4].result.wifiPath, offline)
        XCTAssertEqual(stages.last?.result.urlErrorCode, URLError.notConnectedToInternet.rawValue)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(stages.last?.durationMilliseconds), 10)
        XCTAssertFalse(FileManager.default.fileExists(atPath: Diagnostics.probeFile(in: root).path))
    }

    func testWriteFailureSkipsDependentStagesButStillRunsHTTPS() async throws {
        let root = directory
        defer { try? FileManager.default.removeItem(at: root) }
        let runner = OperationRunner(directory: root) { stage, _ in
            if stage == .fileWrite { throw CocoaError(.fileWriteNoPermission) }
            return StageResult(.success, "Готово")
        }
        let record = try await runner.run(.combined, source: .appIntent)
        let stages = try XCTUnwrap(record.stages)
        XCTAssertEqual(record.outcome, .failure)
        XCTAssertEqual(stages.filter { $0.result.outcome == .skipped }.map(\.stage), [.fileRead, .fileDelete])
        XCTAssertTrue(stages.filter { $0.result.outcome == .skipped }.allSatisfy { $0.startedAt == nil && $0.durationMilliseconds == nil })
        XCTAssertEqual(stages.last?.stage, .https)
        XCTAssertEqual(stages.last?.result.outcome, .success)
    }

    func testCheckpointKeepsCompletedStageWhileNextStageAwaits() async throws {
        let root = directory
        defer { try? FileManager.default.removeItem(at: root) }
        let entered = expectation(description: "Запрос HTTPS начался")
        let release = AsyncStream<Void>.makeStream()
        let runner = OperationRunner(directory: root) { stage, _ in
            if stage == .https {
                entered.fulfill()
                for await _ in release.stream {}
            }
            return StageResult(.success, "Готово")
        }
        let task = Task { try await runner.run(.https, source: .appIntent) }
        await fulfillment(of: [entered], timeout: 3)
        defer { release.continuation.finish() }
        let file = JournalFile(directory: root)
        let persisted = try XCTUnwrap(file.read().first)
        XCTAssertEqual(persisted.stages?.map { $0.result.outcome }, [.success, .running])

        let copied = directory
        defer { try? FileManager.default.removeItem(at: copied) }
        try JournalFile(directory: copied).save([persisted])
        let recovered = try await OperationRunner(directory: copied).records()
        XCTAssertEqual(recovered.first?.outcome, .interrupted)
        XCTAssertEqual(recovered.first?.stages?.map { $0.result.outcome }, [.success, .interrupted])
        XCTAssertNil(recovered.first?.stages?.last?.durationMilliseconds)
        release.continuation.finish()
        let finished = try await task.value
        XCTAssertEqual(finished.outcome, .success)
    }

    func testWifiAvailabilityAndSelectedPathAreIndependent() {
        let cellular = PathSample(status: .satisfied, interfaces: ["Cellular"], isExpensive: true, isConstrained: true)
        let wifi = PathSample(status: .requiresConnection, interfaces: [], isExpensive: false, isConstrained: false)
        let reading = SystemDiagnostics.describe(defaultPath: cellular, wifiPath: wifi)
        XCTAssertEqual(reading.outcome, .success)
        XCTAssertEqual(reading.defaultPath, cellular)
        XCTAssertEqual(reading.wifiPath, wifi)
        let partial = SystemDiagnostics.describe(defaultPath: cellular, wifiPath: nil)
        XCTAssertEqual(partial.outcome, .timedOut)
        XCTAssertEqual(partial.defaultPath, cellular)
        XCTAssertNil(partial.wifiPath)
    }

    func testTransportTimeoutAndHTTPRejectionArePersisted() async throws {
        let root = directory
        defer { try? FileManager.default.removeItem(at: root) }
        let errors: [any Error] = [URLError(.timedOut), ProbeError.httpStatus(503)]
        for error in errors {
            let runner = OperationRunner(directory: root) { stage, _ in
                if stage == .https { throw error }
                return StageResult(.success, "Готово")
            }
            _ = try await runner.run(.https, source: .appIntent)
        }
        let history = try await OperationRunner(directory: root).records()
        XCTAssertEqual(history.map(\.outcome), [.failure, .timedOut])
        XCTAssertEqual(history.first?.stages?.last?.result.httpStatus, 503)
        XCTAssertEqual(history.last?.stages?.last?.result.urlErrorCode, URLError.timedOut.rawValue)
    }

    func testGlobalDeadlineSkipsRequestAfterSlowPathSample() async throws {
        let root = directory
        defer { try? FileManager.default.removeItem(at: root) }
        let runner = OperationRunner(directory: root, budget: .milliseconds(120)) { stage, _ in
            if stage == .networkPath { try await Task.sleep(for: .seconds(10)) }
            return StageResult(.success, "Готово")
        }
        let record = try await runner.run(.https, source: .appIntent)
        XCTAssertEqual(record.outcome, .timedOut)
        XCTAssertEqual(record.stages?.map { $0.result.outcome }, [.timedOut, .skipped])
        XCTAssertNil(record.stages?.last?.startedAt)
    }
}

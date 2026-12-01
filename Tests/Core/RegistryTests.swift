import Foundation
@testable import FriendStoreKit
import FriendStoreModels
@testable import FriendStoreProfiles
@testable import FriendStoreRegistry
import XCTest

final class RegistryTests: XCTestCase, @unchecked Sendable {
    private var directory: URL!
    private var store: RegistryStore!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = RegistryStore(directory: directory, ownBundleID: "org.test.self", version: "0.0.4") { throw ProfileError.missing }
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    func testCreateEditDeleteAndReopen() async throws {
        let id = try await store.put(AppMetadata(name: "Demo", bundleID: "org.demo", version: "1"), now: now)
        let other = RegistryStore(directory: directory, ownBundleID: "org.test.self", version: "0.0.4")
        let loaded = try await other.snapshot()
        XCTAssertEqual(loaded.entries.count, 2)
        XCTAssertEqual(loaded.entries.first { $0.id == id }?.checkedAt, now)
        try await store.put(AppMetadata(name: "Second", bundleID: "org.second", version: "2"), editing: id)
        let edited = try await store.snapshot()
        XCTAssertEqual(edited.entries.first { $0.id == id }?.metadata.name, "Second")
        try await store.remove(id)
        let final = try await other.snapshot()
        XCTAssertEqual(final.entries.map(\.id), [RegistryStore.ownID])
    }

    func testDuplicateAndReimportKeepIdentityAndSource() async throws {
        var input = AppMetadata(name: "Demo", bundleID: "org.demo")
        let first = try await store.put(input)
        do { try await store.put(input); XCTFail("Duplicate manual entry") } catch RegistryError.duplicate {}
        input.source = .ipa
        input.expiration = now
        input.creation = now.addingTimeInterval(-86_400)
        let updated = try await store.put(input)
        XCTAssertEqual(first, updated)
        let state = try await store.snapshot()
        XCTAssertEqual(state.entries.first { $0.id == first }?.metadata.source, .ipa)
        input.bundleID = "ORG.TEST.SELF"
        do { try await store.put(input); XCTFail("Overwrote installed source") } catch RegistryError.own {}
        do { try await store.remove(RegistryStore.ownID); XCTFail("Deleted self") } catch RegistryError.own {}
    }

    func testTimeStatesAtBoundaries() {
        var entry = RegistryEntry(id: UUID(), metadata: AppMetadata())
        XCTAssertEqual(entry.status(at: now), .missing)
        entry.metadata.expiration = now.addingTimeInterval(48 * 3600)
        XCTAssertEqual(entry.status(at: now), .expiring)
        XCTAssertEqual(entry.status(at: now.addingTimeInterval(-1)), .valid)
        XCTAssertEqual(entry.remaining(at: now), 48 * 3600)
        XCTAssertEqual(entry.status(at: entry.metadata.expiration!), .expired)
        XCTAssertEqual(entry.remaining(at: now.addingTimeInterval(49 * 3600)), 0)
        entry.metadata.creation = now.addingTimeInterval(1)
        XCTAssertEqual(entry.status(at: now), .future)
    }

    func testConcurrentInsertsAndChecksDoNotLoseRows() async throws {
        let registry = try XCTUnwrap(store)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<24 {
                group.addTask {
                    try await registry.put(AppMetadata(name: "Demo", bundleID: "org.demo.\(index)"))
                    _ = try await registry.check(all: true)
                }
            }
            try await group.waitForAll()
        }
        let snapshot = try await registry.snapshot()
        XCTAssertEqual(Set(snapshot.entries.map(\.id)).count, 25)
        XCTAssertTrue(snapshot.entries.allSatisfy { $0.checkedAt != nil })
    }

    func testOldJournalAndOfflineBatchUseSameHistory() async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let old = #"[{"id":"7F324555-8BCD-410A-B755-619685628C92","kind":"control","outcome":"success","source":"appIntent","startedAt":"2026-01-01T00:00:00Z","detail":"0.0.3"}]"#
        try Data(old.utf8).write(to: directory.appendingPathComponent("journal.json"))
        let journal = OperationRunner(directory: directory)
        let checks = RegistryChecks(store: store, journal: journal) { "Расписание проверено." }
        let summary = try await checks.all(source: .appIntent)
        XCTAssertTrue(summary.contains("Без профиля: 1"))
        let own = try await checks.own(source: .application)
        XCTAssertEqual(own.result, .failure(.missing))
        let rows = try await journal.records()
        XCTAssertEqual(rows.map(\.kind), [.ownProfile, .registry, .control])
        XCTAssertEqual(rows.map(\.source), [.application, .appIntent, .appIntent])
        XCTAssertEqual(rows[1].outcome, .failure)
        XCTAssertNotNil(rows[0].durationMilliseconds)
        XCTAssertNotNil(rows[1].finishedAt)
        let state = try await store.snapshot()
        XCTAssertEqual(state.thresholds, [24])
        XCTAssertEqual(state.entries.first?.metadata.source, .installed)
    }

    func testInstalledDatesSurviveTransientReadFailureAndMissingClearsThem() async throws {
        let metadata = ProfileMetadata(creation: now, expiration: now.addingTimeInterval(72 * 3600))
        let valid = RegistryStore(directory: directory, ownBundleID: "org.test.self", version: "0.0.4") { metadata }
        let (first, _) = try await valid.check(all: false, now: now)
        XCTAssertEqual(first.entries.first?.status(at: now), .valid)
        XCTAssertEqual(first.entries.first?.metadata.expiration, metadata.expiration)
        let locked = RegistryStore(directory: directory, ownBundleID: "org.test.self", version: "0.0.4") { throw ProfileError.unreadable }
        let (temporary, _) = try await locked.check(all: false, now: now)
        XCTAssertEqual(temporary.entries.first?.status(at: now), .unavailable)
        XCTAssertEqual(temporary.entries.first?.metadata.expiration, metadata.expiration)
        XCTAssertTrue(RegistryWarnings.selected(temporary, now: now).isEmpty)
        let (missing, _) = try await store.check(all: false, now: now)
        XCTAssertEqual(missing.entries.first?.status(at: now), .missing)
        XCTAssertNil(missing.entries.first?.metadata.expiration)
    }

    func testUnreadableRegistryIsNotOverwrittenOnRetry() async throws {
        try await store.put(AppMetadata(name: "Demo", bundleID: "org.demo"))
        let path = directory.appendingPathComponent("registry-v1.json")
        let damaged = Data([0, 1])
        try damaged.write(to: path)
        do {
            _ = try await store.check(all: true)
            XCTFail("Damaged state lost")
        } catch is DecodingError {}
        XCTAssertEqual(try Data(contentsOf: path), damaged)
    }

    func testDuplicatePersistedUUIDRejectedBeforeNotificationPlanning() async throws {
        try await store.put(AppMetadata(name: "Demo", bundleID: "org.demo"))
        var state = try await store.snapshot()
        state.entries.append(try XCTUnwrap(state.entries.last))
        try JSONEncoder().encode(state).write(to: directory.appendingPathComponent("registry-v1.json"))
        do { _ = try await store.snapshot(); XCTFail("Duplicate UUID") } catch RegistryError.damaged {}
    }

    func testNotificationReceiptKeepsFractionalDeadlineAndIgnoresObsoleteDelivery() {
        let end = Date(timeIntervalSinceReferenceDate: 815_000_000.0.nextUp)
        let id = RegistryWarnings.legacyID
        var receipts: [String: Date] = [:]
        RegistryWarnings.restoreReceipt(id: id, timestamp: end.timeIntervalSinceReferenceDate, entries: [id: end], receipts: &receipts)
        XCTAssertEqual(receipts[id], end)
        RegistryWarnings.restoreReceipt(id: id, timestamp: end.timeIntervalSinceReferenceDate - 1, entries: [id: end], receipts: &receipts)
        XCTAssertEqual(receipts[id], end)
        XCTAssertEqual(ProfileReminder.plan(expiration: end, now: end.addingTimeInterval(-60), allowed: true,
                                            previousExpiration: receipts[id], hasPending: false), .keep)
    }

    func testWarningThresholdsRenewalAndLegacyIdentifier() async throws {
        let end = now.addingTimeInterval(72 * 3600)
        let metadata = AppMetadata(name: "Self", bundleID: "self", source: .installed, creation: now, expiration: end)
        var state = RegistrySnapshot(entries: [RegistryEntry(id: RegistryStore.ownID, metadata: metadata)], thresholds: [6,24,48])
        let planned = RegistryWarnings.selected(state, now: now)
        XCTAssertEqual(planned.map(\.hours), [48,24,6])
        XCTAssertEqual(planned[1].id, RegistryWarnings.legacyID)
        let near = end.addingTimeInterval(-3600)
        XCTAssertEqual(RegistryWarnings.selected(state, now: near).map(\.hours), [6])
        XCTAssertEqual(ProfileReminder.plan(expiration: end, now: near, allowed: true,
                                            previousExpiration: end, hasPending: false, leadTime: 21600), .keep)
        state.entries[0].metadata.expiration = end.addingTimeInterval(86400)
        let renewed = RegistryWarnings.selected(state, now: now)
        XCTAssertEqual(planned.map(\.id), renewed.map(\.id))
        XCTAssertEqual(renewed[0].trigger.timeIntervalSince(planned[0].trigger), 86400)
        XCTAssertTrue(RegistryWarnings.selected(state, now: end.addingTimeInterval(86400)).isEmpty)
        try await store.setThreshold(48, enabled: true)
        try await store.setThreshold(24, enabled: false)
        let saved = try await store.snapshot()
        XCTAssertEqual(saved.thresholds, [48])
    }
}

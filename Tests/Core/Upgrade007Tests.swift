import Foundation
@testable import FriendStoreKit
import FriendStoreModels
@testable import FriendStoreProfiles
@testable import FriendStoreRegistry
import FriendStoreUpdates
import XCTest

final class Upgrade007Tests: XCTestCase, @unchecked Sendable {
    // Literal 0.0.6 wire formats, including an observation without previousExpiration.
    // Registry dates are relative to 2001; journal dates use ISO 8601.
    private func restore006(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let state = """
        {"entries":[
          {"id":"29FCC20F-84DF-40C5-A795-517B8F75E440","checkedAt":800000001,
           "metadata":{"name":"FriendStore Core","bundleID":"org.friendstore.core","version":"0.0.6","source":"installed","creation":800000000,"expiration":800604800},
           "updates":{"generation":"A0000000-1111-4222-8333-444444444444","source":{"github":{"repository":"nikmosk56-create/FriendStore"}}},
           "ownUpdate":{"previousVersion":"0.0.5","version":"0.0.6","observedAt":800000001,"creation":800000000,"expiration":800604800},
           "delivery":{"id":"B0000000-1111-4222-8333-444444444444","bundleID":"org.friendstore.core","version":"0.0.7","sha256":"\(String(repeating: "a", count: 64))","previousVersion":"0.0.6","phase":"awaitingInstallation","detail":"Ожидается установка","changedAt":800000002}},
          {"id":"C0000000-1111-4222-8333-444444444444","metadata":{"name":"Контроль","bundleID":"org.test.marker","version":"1","source":"manual"}}
        ],"thresholds":[48,6]}
        """
        let journal = """
        [{"id":"D0000000-1111-4222-8333-444444444444","kind":"packageDelivery","source":"application","startedAt":"2026-12-01T10:00:00Z","outcome":"success","detail":"Контрольная передача"}]
        """
        try Data(state.utf8).write(to: directory.appendingPathComponent("registry-v1.json"))
        try Data(journal.utf8).write(to: directory.appendingPathComponent("journal.json"))
    }

    func testMigrationConfirmsOwnVersionAndSeparatelyComparesProfileDates() async throws {
        for delta in [0.0, 86400.0, -86400.0] {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: dir) }
            try restore006(to: dir)
            let before = Date(timeIntervalSinceReferenceDate: 800604800)
            let store = RegistryStore(directory: dir, ownBundleID: "org.friendstore.core", version: "0.0.7") {
                ProfileMetadata(creation: before.addingTimeInterval(-450000), expiration: before.addingTimeInterval(delta))
            }
            let journal = OperationRunner(directory: dir)
            let checks = RegistryChecks(store: store, journal: journal) { "Готово" }
            _ = try await checks.own(source: .application)
            _ = try await checks.own(source: .application)
            let state = try await store.snapshot()
            XCTAssertEqual(state.thresholds, [48,6])
            XCTAssertTrue(state.entries.contains { $0.metadata.bundleID == "org.test.marker" })
            let entry = try XCTUnwrap(state.entries.first { $0.id == RegistryStore.ownID })
            XCTAssertEqual(entry.updates?.source, .github(repository: "nikmosk56-create/FriendStore", asset: nil))
            XCTAssertEqual(entry.metadata.version, "0.0.7")
            XCTAssertEqual(entry.delivery?.phase, .installationConfirmed)
            XCTAssertEqual(entry.ownUpdate?.previousExpiration, before)
            XCTAssertEqual(entry.ownUpdate?.expiration, before.addingTimeInterval(delta))
            let text = try XCTUnwrap(entry.ownUpdate?.expirationChange)
            XCTAssertTrue(text.contains(delta > 0 ? "увеличился" : delta < 0 ? "сократился" : "не изменилась"))
            let records = try await journal.records()
            XCTAssertTrue(records.contains { $0.detail == "Контрольная передача" })
            XCTAssertEqual(records.filter { $0.detail.contains("0.0.6 → 0.0.7") }.count, 1)
        }
    }

    func testTemporaryReadFailurePreservesBaselineUntilProfileIsReadable() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try restore006(to: dir)
        let locked = RegistryStore(directory: dir, ownBundleID: "org.friendstore.core", version: "0.0.7") { throw ProfileError.unreadable }
        let (state, _) = try await locked.check(all: false)
        let change = state.entries.first { $0.id == RegistryStore.ownID }?.ownUpdate
        XCTAssertNil(change?.expiration)
        XCTAssertNotNil(change?.previousExpiration)
        let old = Date(timeIntervalSinceReferenceDate: 800604800)
        let reopened = RegistryStore(directory: dir, ownBundleID: "org.friendstore.core", version: "0.0.7") {
            ProfileMetadata(creation: old, expiration: old.addingTimeInterval(604800))
        }
        let (after, _) = try await reopened.check(all: true)
        let observed = after.entries.first { $0.id == RegistryStore.ownID }?.ownUpdate
        XCTAssertEqual(observed?.previousExpiration, old)
        XCTAssertEqual(observed?.expiration, old.addingTimeInterval(604800))
    }
}

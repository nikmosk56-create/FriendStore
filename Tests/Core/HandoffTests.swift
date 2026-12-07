import Foundation
@testable import FriendStoreKit
import FriendStoreModels
@testable import FriendStorePackages
@testable import FriendStoreProfiles
@testable import FriendStoreRegistry
@testable import FriendStoreUpdates
import XCTest

final class HandoffTests: XCTestCase, @unchecked Sendable {
    private var directory: URL!
    private var registry: RegistryStore!
    private var journal: OperationRunner!
    private var packages: PackageManager!
    private var handoff: PackageHandoff!
    private let ownID = RegistryStore.ownID
    private let first = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        registry = store("1")
        packages = PackageManager(directory: directory.appendingPathComponent("cache"))
        journal = OperationRunner(directory: directory)
        handoff = PackageHandoff(registry: registry, packages: packages, journal: journal)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func store(_ version: String, shift: TimeInterval = 0, issue: ProfileError? = nil) -> RegistryStore {
        let date = first.addingTimeInterval(shift)
        return RegistryStore(directory: directory, ownBundleID: "org.self", version: version) {
            if let issue { throw issue }
            return ProfileMetadata(creation: date, expiration: date.addingTimeInterval(604800))
        }
    }

    // Exercise the production ZIP parser, digest, cache and durable registry binding.
    private func cached(for id: UUID, bundle: String = "org.self", target: String = "2") async throws -> PackageReceipt {
        let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": bundle,
            "CFBundleShortVersionString": target], format: .binary, options: 0)
        let bytes = storedArchive([ZIPItem("Payload/App.app/Info.plist", plist)])
        let digest = PackageDigest.sha256(bytes)
        let cache = directory.appendingPathComponent("cache")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try bytes.write(to: cache.appendingPathComponent(digest + ".ipa"))
        let url = URL(string: "https://example.org/app.ipa")!
        let release = AppRelease(version: target, url: url, size: bytes.count, sha256: digest)
        let package = try await packages.obtain(release, bundleID: bundle)
        try await registry.bind(id, to: .manifest(url))
        let state = try await registry.snapshot()
        var binding = try XCTUnwrap(state.entries.first { $0.id == id }?.updates)
        binding.release = release
        binding.package = package
        try await registry.commit(binding, for: id)
        return package
    }

    private func own(_ store: RegistryStore) async throws -> RegistryEntry {
        let (state, _) = try await store.check(all: false)
        return try XCTUnwrap(state.entries.first { $0.id == ownID })
    }

    func testFileHandoffAndSelfUpdateAcrossProcessRestart() async throws {
        let base = try await own(registry)
        XCTAssertNil(base.ownUpdate)
        let package = try await cached(for: ownID)
        let ticket = try await handoff.begin(ownID, package: package)
        try await packages.maintain()
        XCTAssertEqual(PackageDigest.sha256(try Data(contentsOf: ticket.file)), package.sha256)
        let prepared = try await own(registry)
        XCTAssertEqual(prepared.delivery?.phase, .awaitingSignature)
        do { _ = try await handoff.begin(ownID, package: package); XCTFail("duplicate sheet") } catch UpdateError.busy {}
        try await handoff.finish(ticket, outcome: .completed)
        let shared = try await own(registry)
        XCTAssertEqual(shared.delivery?.phase, .handedOff)
        XCTAssertNil(ExternalProvider().observedInstallation(for: shared))
        XCTAssertFalse(FileManager.default.fileExists(atPath: ticket.file.path))
        try await handoff.waitForInstallation(ownID, attempt: ticket.id)
        let pending = try await own(registry)
        XCTAssertEqual(pending.delivery?.phase, .awaitingInstallation)
        let updatedStore = store("2", shift: 86400)
        let checks = RegistryChecks(store: updatedStore, journal: journal) { "Готово" }
        _ = try await checks.own(source: .application)
        let updated = try await own(updatedStore)
        XCTAssertNil(updated.updates?.package)
        XCTAssertEqual(updated.ownUpdate?.previousVersion, "1")
        XCTAssertEqual(updated.ownUpdate?.expiration, first.addingTimeInterval(691200))
        XCTAssertEqual(ExternalProvider().observedInstallation(for: updated)?.version, "2")
        let history = try await journal.records()
        XCTAssertEqual(history.filter { $0.kind == .packageDelivery && $0.registryEntryID == ownID }.count, 3)
        XCTAssertTrue(history.contains { $0.kind == .ownProfile && $0.detail.contains("Запущен FriendStore 2") })
    }

    func testCancelFailureStaleCallbackAndCorruptCache() async throws {
        let package = try await cached(for: ownID)
        let a = try await handoff.begin(ownID, package: package)
        try await handoff.finish(a, outcome: .cancelled)
        let cancelled = try await own(registry)
        XCTAssertEqual(cancelled.delivery?.phase, .packageVerified)
        let b = try await handoff.begin(ownID, package: package)
        try await handoff.finish(a, outcome: .completed)
        try await handoff.finish(b, outcome: .failed("Ошибка получателя"))
        let failed = try await own(registry)
        XCTAssertEqual(failed.delivery?.phase, .failed)
        XCTAssertEqual(failed.delivery?.detail, "Ошибка получателя")
        let file = try await packages.export(package)
        try Data(repeating: 0, count: package.size).write(to: file)
        do { _ = try await handoff.begin(ownID, package: package); XCTFail("corrupt file") } catch PackageError.checksum {}
        let records = try await journal.records()
        XCTAssertEqual(records.first?.outcome, .failure)
        XCTAssertTrue(records.contains { $0.outcome == .cancelled })
    }

    func testImportAndOtherVersionCannotConfirmExternalInstallation() async throws {
        let id = try await registry.put(AppMetadata(name: "Demo", bundleID: "org.demo", version: "1"))
        let p = try await cached(for: id, bundle: "org.demo")
        let ticket = try await handoff.begin(id, package: p)
        try await handoff.finish(ticket, outcome: .completed)
        try await handoff.waitForInstallation(id, attempt: ticket.id)
        try await registry.put(p.metadata)
        let (state, _) = try await store("2").check(all: true)
        let other = try XCTUnwrap(state.entries.first { $0.id == id })
        XCTAssertEqual(other.metadata.version, "2")
        XCTAssertEqual(other.delivery?.phase, .awaitingInstallation)
        XCTAssertNil(ExternalProvider().observedInstallation(for: other))
    }

    func testMissingProfileAfterOrdinaryUpdateAndRecoveryWithoutHandoff() async throws {
        _ = try await own(registry)
        let missing = try await own(store("2", issue: .missing))
        XCTAssertEqual(missing.ownUpdate?.previousVersion, "1")
        XCTAssertEqual(missing.ownUpdate?.profileError, .missing)
        XCTAssertNil(missing.ownUpdate?.expiration)
        let reread = try await own(store("2", shift: 12))
        XCTAssertEqual(reread.ownUpdate?.previousVersion, "1")
        XCTAssertEqual(reread.ownUpdate?.creation, first.addingTimeInterval(12))
        XCTAssertNil(reread.delivery)
        let renewed = try await own(store("2", shift: 24))
        XCTAssertEqual(renewed.ownUpdate?.previousVersion, "2")
        XCTAssertNil(ExternalProvider().observedInstallation(for: renewed))
    }

    func testSameVersionAndUnrelatedUpgradeLeaveTargetPending() async throws {
        _ = try await own(registry)
        let package = try await cached(for: ownID)
        let ticket = try await handoff.begin(ownID, package: package)
        try await handoff.finish(ticket, outcome: .completed)
        let same = try await own(store("1", shift: 60))
        XCTAssertEqual(same.delivery?.phase, .handedOff)
        let other = try await own(store("3", shift: 120))
        XCTAssertEqual(other.delivery?.phase, .handedOff)
        XCTAssertNil(ExternalProvider().observedInstallation(for: other))
    }
}

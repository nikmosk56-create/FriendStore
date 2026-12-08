import Foundation
import XCTest
@testable import FriendStoreKit
@testable import FriendStorePackages
@testable import FriendStoreRegistry
@testable import FriendStoreUpdates

final class SideInstallerProviderTests: XCTestCase, @unchecked Sendable {
    private var dir: URL!
    private var store: RegistryStore!
    private var packages: PackageManager!
    private var provider: SideInstallerProvider!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = RegistryStore(directory: dir, ownBundleID: "org.friendstore.signed", originalID: "org.friendstore.core", version: "0.0.7")
        packages = PackageManager(directory: dir.appendingPathComponent("packages"))
        provider = SideInstallerProvider(store: store, packages: packages, journal: OperationRunner(directory: dir))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func prepare(_ bundle: String) async throws -> (UUID, Data) {
        let data = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": bundle,
            "CFBundleShortVersionString": "0.1.0"], format: .binary, options: 0)
        let ipa = storedArchive([ZIPItem("Payload/App.app/Info.plist", data)])
        let url = dir.appendingPathComponent("fixture.ipa")
        try ipa.write(to: url)
        let receipt = try await packages.importIPA(url)
        return (try await store.remember(receipt), ipa)
    }

    func testInstallSuppliesExactVerifiedFileAcrossResigningAndNeverConfirmsOnOpen() async throws {
        let (id, expected) = try await prepare("org.friendstore.core")
        XCTAssertEqual(id, RegistryStore.ownID)
        let token = try await provider.start(.install, id: id, source: .application)
        let link = try XCTUnwrap(URLComponents(url: SideInstallerProvider.shortcutURL(.install, token: token), resolvingAgainstBaseURL: false))
        XCTAssertEqual(link.scheme, "shortcuts")
        XCTAssertEqual(link.queryItems?.first?.value, "FriendStore Install")
        let bytes = try await provider.file(token)
        XCTAssertEqual(bytes, expected)
        do { _ = try await provider.file(token); XCTFail("The request issued the file twice") }
        catch RegistryError.changed {}
        let state = try await store.snapshot()
        let row = try XCTUnwrap(state.entries.first)
        XCTAssertEqual(row.metadata.version, "0.0.7")
        XCTAssertEqual(row.delivery?.phase, .awaitingInstallation)
        XCTAssertEqual(row.localPackage?.metadata.bundleID, "org.friendstore.core")
        let next = RegistryStore(directory: dir, ownBundleID: "org.friendstore.signed", originalID: "org.friendstore.core", version: "0.1.0")
        let (updated, _) = try await next.check(all: false)
        XCTAssertEqual(updated.entries.first?.delivery?.phase, .installationConfirmed)
    }

    func testRefreshNeedsExplicitMappingAndNewDateComesOnlyFromReport() async throws {
        let (id, _) = try await prepare("org.example.demo")
        do { _ = try await store.startProvider(.refresh, entryID: id); XCTFail("Unmapped target") } catch RegistryError.unmapped {}
        try await store.mapInstalledID(id, value: "org.user.demo")
        let token = try await provider.start(.refresh, id: id, source: .application)
        let day = Date().addingTimeInterval(86_400)
        do { _ = try await provider.report(token, bundleID: "org.example.demo", version: "1", expiry: day); XCTFail("Wrong target") }
        catch RegistryError.changed {}
        let report = try await provider.report(token, bundleID: "org.user.demo", version: "1", expiry: day)
        XCTAssertTrue(report.contains("неизвестна"))
        let later = try await provider.start(.refreshAll, id: nil, source: .appIntent)
        let same = try await provider.report(later, bundleID: "org.user.demo", version: "1", expiry: day)
        XCTAssertTrue(same.contains("не изменилась"))
        do { _ = try await provider.report(later, bundleID: "org.user.demo", version: "1", expiry: .now); XCTFail("Replay") }
        catch RegistryError.changed {}
        let after = try await store.snapshot()
        let row = try XCTUnwrap(after.entries.first { $0.id == id })
        XCTAssertNil(row.metadata.expiration)
        XCTAssertEqual(row.providerObservation?.expiration, day)
        XCTAssertEqual(row.status(at: day.addingTimeInterval(-3600)), .expiring)
        XCTAssertEqual(row.status(at: day.addingTimeInterval(60)), .expired)
    }

    func testOnlyExpectedVersionChangesDeliveryToProviderObservation() async throws {
        let (id, _) = try await prepare("org.example.demo")
        try await store.mapInstalledID(id, value: "org.user.demo")
        let install = try await provider.start(.install, id: id, source: .application)
        _ = try await provider.file(install)
        let expiry = Date().addingTimeInterval(86400)
        _ = try await provider.report(install, bundleID: "org.user.demo", version: "0.0.7", expiry: expiry)
        let old = try await store.snapshot().entries.first { $0.id == id }
        XCTAssertEqual(old?.delivery?.phase, .awaitingInstallation)
        let check = try await provider.start(.refresh, id: id, source: .application)
        _ = try await provider.report(check, bundleID: "org.user.demo", version: "0.1.0", expiry: expiry)
        let new = try await store.snapshot().entries.first { $0.id == id }
        XCTAssertEqual(new?.delivery?.phase, .providerObserved)
        XCTAssertNil(ExternalProvider().observedInstallation(for: try XCTUnwrap(new)))
    }

    func testExpiredReplacedOrFailedRequestCannotReadIPA() async throws {
        let (id, _) = try await prepare("org.example.demo")
        let old = try await store.startProvider(.install, entryID: id, now: Date().addingTimeInterval(-86405))
        do { _ = try await provider.file(old); XCTFail("Old token") } catch RegistryError.changed {}
        let replaced = try await store.startProvider(.install, entryID: id)
        let current = try await store.startProvider(.install, entryID: id)
        do { _ = try await provider.file(replaced); XCTFail("Replaced token") } catch RegistryError.changed {}
        try await provider.openFailed(current)
        do { _ = try await provider.file(current); XCTFail("Failed handoff") } catch RegistryError.changed {}
    }

    func testModifiedCacheDoesNotReturnIntentFile() async throws {
        let (id, _) = try await prepare("org.example.demo")
        let state = try await store.snapshot()
        let receipt = try XCTUnwrap(state.entries.first { $0.id == id }?.localPackage)
        let url = try await packages.export(receipt)
        try Data(repeating: 0, count: receipt.size).write(to: url)
        let token = try await store.startProvider(.install, entryID: id)
        do { _ = try await provider.file(token); XCTFail("Changed bytes") } catch PackageError.checksum {}
        let row = try await store.pending(token, action: .install)
        XCTAssertNil(row.delivery)
    }
    func test007RegistryKeepsPreviousExpiryLegacyRowsAndThresholds() async throws {
        let fixture = """
        {"entries":[{"id":"29FCC20F-84DF-40C5-A795-517B8F75E440",
        "metadata":{"name":"FriendStore Core","bundleID":"org.friendstore.signed","version":"0.0.7","source":"installed"},
        "ownUpdate":{"previousVersion":"0.0.6","version":"0.0.7","observedAt":500,"previousExpiration":200,"expiration":900}},
        {"id":"10000000-eeee-4eee-8eee-000000000001",
        "metadata":{"name":"Legacy","bundleID":"com.example.old","version":"1","source":"manual"}}],
        "thresholds":[6,48]}
        """
        let file = dir.appendingPathComponent("registry-v1.json")
        try Data(fixture.utf8).write(to: file)
        let snapshot = try await store.snapshot()
        let row = try XCTUnwrap(snapshot.entries.first { $0.id == RegistryStore.ownID })
        XCTAssertEqual(row.packageID, "org.friendstore.core")
        XCTAssertEqual(row.installedID, "org.friendstore.signed")
        XCTAssertNil(row.providerRequest)
        XCTAssertEqual(row.ownUpdate?.previousExpiration, Date(timeIntervalSinceReferenceDate: 200))
        XCTAssertEqual(snapshot.thresholds, [6, 48])
        XCTAssertEqual(snapshot.entries.filter { $0.managed }.map { $0.id }, [row.id])
        _ = try await store.startProvider(.refreshAll, entryID: nil)
        let reloaded = try JSONDecoder().decode(RegistrySnapshot.self, from: Data(contentsOf: file))
        XCTAssertEqual(reloaded.entries.count, 2)
        XCTAssertEqual(reloaded.thresholds, snapshot.thresholds)
        XCTAssertNil(reloaded.entries.first { !$0.managed }?.providerRequest)
    }
}

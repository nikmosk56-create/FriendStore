import Foundation
@testable import FriendStoreKit
import FriendStoreModels
@testable import FriendStorePackages
@testable import FriendStoreRegistry
@testable import FriendStoreUpdates
import XCTest

private let feed = URL(string: "https://example.org/app.json")!
private let asset = URL(string: "https://example.org/Demo.ipa")!

private actor MockTransfer: HTTPSFetching {
    var responses: [URL: Data] = [:]
    var slow: URL?
    var waiting = false
    var notes = 0
    func set(_ data: Data, at url: URL) { responses[url] = data }
    func pause(_ url: URL) { slow = url }
    func notified() -> Bool { notes += 1; return true }
    func fetch(_ url: URL, limit: Int, into file: URL?, timeout: TimeInterval) async throws -> Data {
        guard let data = responses[url] else { throw URLError(.notConnectedToInternet) }
        if let file { try data.prefix(1).write(to: file) }
        if url == slow {
            waiting = true
            defer { waiting = false }
            try await Task.sleep(for: .seconds(20))
        }
        guard data.count <= limit else { throw PackageError.tooLarge }
        if let file { try data.write(to: file); return Data() }
        return data
    }
}

final class UpdateTests: XCTestCase, @unchecked Sendable {
    private var directory: URL!
    private var registry: RegistryStore!
    private var journal: OperationRunner!
    private var packages: PackageManager!
    private var manager: UpdateManager!
    private var transport: MockTransfer!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        registry = RegistryStore(directory: directory, ownBundleID: "org.self", version: "5")
        journal = OperationRunner(directory: directory)
        let client = MockTransfer()
        transport = client
        packages = PackageManager(directory: directory.appendingPathComponent("cache"), transport: client)
        manager = UpdateManager(registry: registry, journal: journal, packages: packages, transport: client) { _, _, _ in
            await client.notified()
        }
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    func testVersionPrecedenceAndInvalidInputs() throws {
        XCTAssertEqual(AppVersion("v1.2"), AppVersion("1.2.0+build.3"))
        let order = ["1.2.0-1", "1.2.0-alpha", "1.2.0-alpha.2", "1.2.0-alpha.11", "1.2.0", "1.10", "2"]
        for (left, right) in zip(order, order.dropFirst()) {
            XCTAssertLessThan(try XCTUnwrap(AppVersion(left)), try XCTUnwrap(AppVersion(right)))
        }
        for invalid in ["", ".", "01.2", "1.2.3.4", "1.0-", "1+bad+more", "1-01", "1+ф", "v"] {
            XCTAssertNil(AppVersion(invalid))
        }
    }

    private func ipa(_ bundleID: String = "org.demo", _ version: String = "2.0") throws -> Data {
        let info = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": bundleID,
            "CFBundleShortVersionString": version], format: .binary, options: 0)
        return storedArchive([ZIPItem("Payload/Demo.app/Info.plist", info)])
    }

    private func release(_ data: Data) -> AppRelease {
        AppRelease(version: "v2.0", url: asset, size: data.count, sha256: PackageDigest.sha256(data))
    }

    private func configure(_ data: Data) async throws -> UUID {
        let id = try await registry.put(AppMetadata(name: "Demo", bundleID: "org.demo", version: "1.0"))
        let manifest: [String: Any] = ["bundleID": "org.demo", "version": "v2.0", "url": asset.absoluteString,
                                       "size": data.count, "sha256": PackageDigest.sha256(data)]
        await transport.set(try JSONSerialization.data(withJSONObject: manifest), at: feed)
        await transport.set(data, at: asset)
        try await manager.configure(id, source: .manifest(feed))
        return id
    }

    func testUpdateStepsResumeAfterDiscoveryDownloadAndDelivery() async throws {
        let bytes = try ipa()
        let id = try await configure(bytes)
        func row() async throws -> RegistryEntry {
            let reopened = RegistryStore(directory: directory, ownBundleID: "org.self", version: "5")
            let snapshot = try await reopened.snapshot()
            return try XCTUnwrap(snapshot.entries.first { $0.id == id })
        }
        let before = try await row()
        XCTAssertEqual(UpdateStep.next(for: before, at: .now), .check)
        _ = try await manager.check(id, source: .application)
        let found = try await row()
        XCTAssertEqual(UpdateStep.next(for: found, at: .now), .download(release(bytes)))
        let package = try await manager.download(id, confirmed: release(bytes))
        let ready = try await row()
        XCTAssertEqual(UpdateStep.next(for: ready, at: .now), .share(package))

        let handoff = PackageHandoff(registry: registry, packages: packages, journal: journal)
        let ticket = try await handoff.begin(id, package: package)
        try await handoff.finish(ticket, outcome: .completed, waitForResult: true)
        let waiting = try await row()
        XCTAssertEqual(UpdateStep.next(for: waiting, at: .now), .waiting)
        XCTAssertEqual(waiting.delivery?.phase, .awaitingInstallation)
        XCTAssertEqual(waiting.metadata.version, "1.0")
        var binding = try XCTUnwrap(waiting.updates)
        let newer = AppRelease(version: "3", url: asset, size: 15, sha256: String(repeating: "b", count: 64))
        binding.release = newer
        try await registry.commit(binding, for: id)
        let changed = try await row()
        XCTAssertEqual(UpdateStep.next(for: changed, at: .now), .download(newer))
    }

    func testPrepareBeforeExpiryWithoutChangingProfileOrDowngrading() async throws {
        let bytes = try ipa()
        let id = try await configure(bytes)
        let now = Date()
        let expiry = now.addingTimeInterval(86400)
        let metadata = AppMetadata(name: "Demo", bundleID: "org.demo", version: "2.0", source: .manual,
                                   creation: now.addingTimeInterval(-86400), expiration: expiry)
        try await registry.put(metadata, editing: id)
        _ = try await manager.check(id, source: .application)
        _ = try await manager.download(id, confirmed: release(bytes))
        let state = try await registry.snapshot()
        let entry = try XCTUnwrap(state.entries.first { $0.id == id })
        XCTAssertEqual(entry.metadata.expiration, expiry)
        XCTAssertNil(entry.delivery)
        XCTAssertTrue(entry.needsProfileUpdate(at: now))
        XCTAssertTrue(entry.needsProfileUpdate(at: expiry))
        XCTAssertFalse(entry.needsProfileUpdate(at: now.addingTimeInterval(-172801)))
        let older = AppRelease(version: "1", url: asset, size: bytes.count, sha256: release(bytes).sha256)
        XCTAssertFalse(UpdateStep.canPrepare(older, for: entry, at: now))
        let noDigest = AppRelease(version: "3", url: asset, size: bytes.count, sha256: nil)
        var binding = try XCTUnwrap(entry.updates)
        binding.release = noDigest
        try await registry.commit(binding, for: id)
        let after = try await registry.snapshot()
        XCTAssertEqual(UpdateStep.next(for: try XCTUnwrap(after.entries.first { $0.id == id }), at: now), .missingDigest)
    }

    func testGitHubStableReleaseSelectsNamedIPAAndReadsDigest() async throws {
        let source = UpdateSource.github(repository: "demo/repo", asset: "Demo.ipa")
        let url = try ReleaseCatalog.endpoint(source)
        XCTAssertEqual(url.absoluteString, "https://api.github.com/repos/demo/repo/releases/latest")
        let hash = String(repeating: "a", count: 64)
        let file: [String: Any] = ["name": "Demo.ipa", "size": 12, "browser_download_url": asset.absoluteString, "digest": "sha256:" + hash]
        let payload: [String: Any] = ["tag_name": "v2", "draft": false, "prerelease": false,
                                      "assets": [file, file.merging(["name": "Other.ipa"]) { _, new in new }]]
        await transport.set(try JSONSerialization.data(withJSONObject: payload), at: url)
        let fetched = try await ReleaseCatalog.latest(source, bundleID: "org.demo", transport: transport)
        XCTAssertEqual(fetched.sha256, hash)
        do {
            _ = try await ReleaseCatalog.latest(.github(repository: "demo/repo", asset: nil), bundleID: "org.demo", transport: transport)
            XCTFail("Ambiguous release")
        } catch UpdateError.asset {}
        XCTAssertThrowsError(try ReleaseCatalog.endpoint(.github(repository: "../a", asset: nil)))
        XCTAssertThrowsError(try ReleaseCatalog.endpoint(.manifest(URL(string: "http://example.org/app.json")!)))
    }

    func testHashAndCacheValidation() async throws {
        XCTAssertEqual(PackageDigest.sha256(Data("abc".utf8)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let data = try ipa(), value = release(data)
        await transport.set(data, at: asset)
        _ = try await packages.obtain(value, bundleID: "org.demo")
        let receipt = try await packages.obtain(value, bundleID: "org.demo")
        let url = try await packages.export(receipt)
        XCTAssertEqual(try Data(contentsOf: url), data)
        var damaged = data
        damaged[0] ^= 1
        try damaged.write(to: url)
        do { _ = try await packages.export(receipt); XCTFail("Corrupt cache") } catch PackageError.checksum {}
    }

    func testRejectsMismatchMalformedIPAAndCleansPartials() async throws {
        let data = try ipa()
        await transport.set(data, at: asset)
        for (candidate, expected) in [
            (AppRelease(version: "2", url: asset, size: data.count + 1, sha256: PackageDigest.sha256(data)), PackageError.size),
            (AppRelease(version: "2", url: asset, size: data.count, sha256: String(repeating: "f", count: 64)), .checksum),
            (AppRelease(version: "3", url: asset, size: data.count, sha256: PackageDigest.sha256(data)), .identity)
        ] {
            do { _ = try await packages.obtain(candidate, bundleID: "org.demo"); XCTFail("Accepted mismatch") }
            catch { XCTAssertEqual(error as? PackageError, expected) }
        }
        do { _ = try await packages.obtain(release(data), bundleID: "org.other"); XCTFail("Wrong bundle") } catch PackageError.identity {}
        let invalid = Data("not a ZIP".utf8)
        await transport.set(invalid, at: asset)
        do { _ = try await packages.obtain(release(invalid), bundleID: "org.demo"); XCTFail("Invalid ZIP") } catch RegistryError.archive {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("cache").path), [])
    }

    func testDiscoveryNotifiesOnceAndDownloadNeverChangesCurrentVersion() async throws {
        let data = try ipa(), id = try await configure(data)
        _ = try await manager.checkAll(source: .appIntent)
        _ = try await manager.check(id, source: .application)
        let count = await transport.notes
        XCTAssertEqual(count, 1)
        var snapshot = try await registry.snapshot()
        XCTAssertNil(snapshot.entries.first { $0.id == id }?.updates?.package)
        let receipt = try await manager.download(id, confirmed: release(data))
        XCTAssertEqual(receipt.metadata.version, "2.0")
        snapshot = try await registry.snapshot()
        let row = try XCTUnwrap(snapshot.entries.first { $0.id == id })
        XCTAssertEqual(row.metadata.version, "1.0")
        XCTAssertEqual(row.updates?.package?.sha256, receipt.sha256)
        let records = try await journal.records()
        XCTAssertEqual(records.first?.registryEntryID, id)
        XCTAssertEqual(records.first?.kind, .packageDownload)
        let file = try await packages.export(receipt)
        guard case .requiresExternalAction = try await ExternalProvider().sign(receipt, file: file),
              case .requiresExternalAction = try await ExternalProvider().install(receipt, file: file) else {
            return XCTFail("Unexpected provider completion")
        }
    }

    func testOfflineAndStaleConsent() async throws {
        let id = try await registry.put(AppMetadata(name: "App", bundleID: "org.demo", version: "1"))
        try await manager.configure(id, source: .manifest(feed))
        do { _ = try await manager.check(id, source: .appIntent); XCTFail("Offline") }
        catch let error as URLError { XCTAssertEqual(error.code, .notConnectedToInternet) }
        let snapshot = try await registry.snapshot()
        XCTAssertNotNil(snapshot.entries.first { $0.id == id }?.updates?.lastError)
        do { _ = try await manager.download(id, confirmed: release(try ipa())); XCTFail("Stale release") } catch UpdateError.stale {}
    }

    func testConcurrentDownloadCancellationAndCleanup() async throws {
        let data = try ipa(), id = try await configure(data)
        _ = try await manager.check(id, source: .application)
        await transport.pause(asset)
        let candidate = release(data)
        let job = Task { try await manager.download(id, confirmed: candidate) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !(await transport.waiting), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        do { _ = try await manager.download(id, confirmed: candidate); XCTFail("Duplicate download") } catch UpdateError.busy {}
        await manager.cancel(id)
        do { _ = try await job.value; XCTFail("Cancelled transfer") } catch is CancellationError {}
        let records = try await journal.records()
        XCTAssertEqual(records.first?.outcome, .cancelled)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("cache").path), [])
    }

    func testMigrationFrom004AndBindingGeneration() async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let id = UUID()
        let old = #"{"thresholds":[24],"entries":[{"id":"UUID","metadata":{"name":"Demo","bundleID":"org.demo","version":"1","source":"ipa"}}]}"#
        try Data(old.replacingOccurrences(of: "UUID", with: id.uuidString).utf8).write(to: directory.appendingPathComponent("registry-v1.json"))
        let original = try await registry.snapshot()
        XCTAssertNil(original.entries.first { $0.id == id }?.updates)
        try await manager.configure(id, source: .manifest(feed))
        let configured = try await registry.snapshot()
        let previous = try XCTUnwrap(configured.entries.first { $0.id == id }?.updates)
        try await registry.put(AppMetadata(name: "Demo", bundleID: "org.demo", version: "3", source: .ipa))
        do { try await registry.commit(previous, for: id); XCTFail("Stale write") } catch RegistryError.changed {}
        let updated = try await registry.snapshot()
        XCTAssertEqual(updated.entries.first { $0.id == id }?.updates?.source, .manifest(feed))
    }
}

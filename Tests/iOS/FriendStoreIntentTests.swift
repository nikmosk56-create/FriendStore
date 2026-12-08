import AppIntents
import FriendStoreIntents
import FriendStoreKit
import FriendStoreModels
import FriendStoreProfiles
import FriendStoreRegistry
import XCTest

final class FriendStoreIntentTests: XCTestCase {
    func testProfileIntentUsesBackgroundModeAndReportsMissingSimulatorProfile() async throws {
        XCTAssertEqual(CheckProfileExpiryIntent.supportedModes, .background)
        #if targetEnvironment(simulator)
        do {
            _ = try await CheckProfileExpiryIntent().perform()
            XCTFail("Unsigned simulator test host should have no embedded profile")
        } catch {
            XCTAssertEqual(error as? ProfileError, .missing)
        }
        #endif
    }

    func testBatchIntentReturnsSummaryAndJournalsItsSource() async throws {
        XCTAssertEqual(CheckAllProfilesIntent.supportedModes, .background)
        let value = try await CheckAllProfilesIntent().perform()
        XCTAssertTrue(try XCTUnwrap(value.value).contains("Проверено записей"))
        let rows = try await OperationRunner.shared.records()
        let batch = try XCTUnwrap(rows.first { $0.kind == .registry })
        XCTAssertEqual(batch.source, .appIntent)
        XCTAssertNotNil(batch.durationMilliseconds)
    }

    func testBackgroundUpdateIntentUsesJournalWithoutAnySource() async throws {
        XCTAssertEqual(CheckUpdatesIntent.supportedModes, .background)
        let response = try await CheckUpdatesIntent().perform()
        XCTAssertFalse(try XCTUnwrap(response.value).isEmpty)
        let rows = try await OperationRunner.shared.records()
        XCTAssertTrue(rows.contains { $0.kind == .updateCheck && $0.source == .appIntent })
    }

    func testProviderActionsUseBackgroundModeAndRejectInvalidFileRequest() async throws {
        XCTAssertEqual(VerifiedIPAIntent.supportedModes, .background)
        XCTAssertEqual(ProviderTargetIntent.supportedModes, .background)
        XCTAssertEqual(ProviderProfileIntent.supportedModes, .background)
        XCTAssertEqual(BeginProviderRefreshIntent.supportedModes, .background)
        let intent = VerifiedIPAIntent()
        intent.request = "invalid"
        do {
            _ = try await intent.perform()
            XCTFail("Invalid request issued an IPA")
        } catch RegistryError.invalid {}
    }
}

import AppIntents
import FriendStoreIntents
import FriendStoreKit
import FriendStoreModels
import FriendStoreProfiles
import XCTest

final class RunCoreTestIntentTests: XCTestCase {
    func testDiagnosticIntentsUseBackgroundModeAndStorageIntentWritesStages() async throws {
        XCTAssertEqual(TestHTTPSIntent.supportedModes, .background)
        XCTAssertEqual(TestStorageIntent.supportedModes, .background)
        XCTAssertEqual(RunBackgroundSuiteIntent.supportedModes, .background)
        _ = try await TestStorageIntent().perform()
        let latest = try await OperationRunner.shared.records().first
        XCTAssertEqual(latest?.source, .appIntent)
        XCTAssertEqual(latest?.kind, .storage)
        XCTAssertEqual(latest?.outcome, .success)
        XCTAssertNotNil(latest?.stages?.first?.result.protectedDataAvailable)
        XCTAssertEqual(latest?.stages?.map { $0.result.outcome }, [.success, .success, .success, .success])
    }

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

    func testIntentReturnsTextAndPersistsItsSource() async throws {
        XCTAssertEqual(RunCoreTestIntent.supportedModes, .background)
        let before = try await OperationRunner.shared.records().first?.id
        let result = try await RunCoreTestIntent().perform()
        let records = try await OperationRunner.shared.records()
        let last = try XCTUnwrap(records.first)
        XCTAssertNotEqual(last.id, before)
        XCTAssertEqual(last.source, .appIntent)
        XCTAssertEqual(last.kind, .control)
        XCTAssertEqual(last.outcome, .success)
        let returned = try XCTUnwrap(result.value)
        XCTAssertTrue(returned.hasPrefix(last.detail))
    }
}

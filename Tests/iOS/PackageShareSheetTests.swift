import FriendStoreUpdates
@testable import FriendStoreViews
import UIKit
import XCTest

final class PackageShareSheetTests: XCTestCase {
    @MainActor
    func testSystemActivityCompletionCancellationAndError() async {
        func deliver(completed: Bool, error: Error? = nil) async -> ShareOutcome {
            await withCheckedContinuation { continuation in
                let controller = PackageShareSheet.controller(file: URL(fileURLWithPath: "/tmp/demo.ipa")) {
                    continuation.resume(returning: $0)
                }
                controller.completionWithItemsHandler?(.airDrop, completed, nil, error)
            }
        }
        guard case .completed = await deliver(completed: true) else { return XCTFail("missing handoff") }
        guard case .cancelled = await deliver(completed: false) else { return XCTFail("missing cancellation") }
        let error = NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Ошибка передачи"])
        guard case .failed(let reason) = await deliver(completed: true, error: error) else { return XCTFail("missing error") }
        XCTAssertEqual(reason, "Ошибка передачи")
    }
}

import Foundation
import FriendStoreModels
import XCTest
@testable import FriendStoreKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class HTTPSTests: XCTestCase {
    private func session(_ handler: URLProtocol.Type) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [handler]
        return URLSession(configuration: configuration)
    }

    func testHEADUsesHTTPSAndAcceptsSuccessfulResponse() async throws {
        let client = session(StubResponse.self)
        defer { client.invalidateAndCancel() }
        let result = try await Diagnostics.checkHTTPS(session: client)
        XCTAssertTrue(result.detail.contains("204"))
        XCTAssertEqual(result.httpStatus, 204)
    }

    func testNonSuccessStatusFails() async throws {
        let client = session(UnavailableResponse.self)
        defer { client.invalidateAndCancel() }
        do {
            _ = try await Diagnostics.checkHTTPS(session: client)
            XCTFail("HTTP 503 должен завершить проверку ошибкой")
        } catch ProbeError.httpStatus(let code) {
            XCTAssertEqual(code, 503)
        }
    }

    func testCombinedRunUsesRealFilesAndControlledHTTPResponse() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let client = session(StubResponse.self)
        defer { client.invalidateAndCancel() }
        let runner = OperationRunner(directory: root) { stage, id in
            if stage == .https { return try await Diagnostics.checkHTTPS(session: client) }
            return try await Diagnostics.perform(stage, runID: id, in: root)
        }
        let record = try await runner.run(.combined, source: .application)
        let stages = try XCTUnwrap(record.stages)
        XCTAssertEqual(record.outcome, .success)
        XCTAssertEqual(stages.last?.result.httpStatus, 204)
        XCTAssertNotNil(stages.last?.durationMilliseconds)
        #if os(iOS)
        let path = try XCTUnwrap(stages.first { $0.stage == .networkPath })
        XCTAssertNotNil(path.result.defaultPath)
        XCTAssertNotNil(path.result.wifiPath)
        #endif
    }
}

private class StubResponse: URLProtocol {
    class var status: Int { 204 }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard request.url?.absoluteString == "https://example.com/", request.httpMethod == "HEAD",
              let response = HTTPURLResponse(url: Diagnostics.endpoint, statusCode: Self.status,
                                             httpVersion: "HTTP/1.1", headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class UnavailableResponse: StubResponse {
    override class var status: Int { 503 }
}

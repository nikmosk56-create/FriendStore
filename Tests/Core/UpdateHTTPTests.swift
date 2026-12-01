import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import FriendStorePackages
import XCTest

private final class ReleaseProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url else { return }
        if url.path == "/wait" { return }
        let code = url.path == "/forbidden" ? 403 : 200
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("123".utf8))
        client?.urlProtocol(self, didLoad: Data("456".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class UpdateHTTPTests: XCTestCase, @unchecked Sendable {
    private let client = HTTPSClient(protocolClasses: [ReleaseProtocol.self])
    func testActualSessionCollectsMetadataAndBoundsChunkedResponse() async throws {
        let url = URL(string: "https://example.org/ok")!
        let bytes = try await client.fetch(url, limit: 6, into: nil, timeout: 3)
        XCTAssertEqual(bytes, Data("123456".utf8))
        do { _ = try await client.fetch(url, limit: 4, into: nil, timeout: 3); XCTFail("Too large") }
        catch PackageError.tooLarge {}
    }

    func testActualSessionChecksStatusAndCancellation() async throws {
        do {
            _ = try await client.fetch(URL(string: "https://example.org/forbidden")!, limit: 20, into: nil, timeout: 3)
            XCTFail("HTTP error")
        } catch PackageError.http(403) {}
        let wait = Task { try await client.fetch(URL(string: "https://example.org/wait")!, limit: 20, into: nil, timeout: 3) }
        try await Task.sleep(for: .milliseconds(30))
        wait.cancel()
        do { _ = try await wait.value; XCTFail("No cancellation") } catch is CancellationError {}
    }
}

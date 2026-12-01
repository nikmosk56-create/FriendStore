import Foundation

public enum UpdateSource: Codable, Equatable, Sendable {
    case github(repository: String, asset: String?)
    case manifest(URL)

    public var label: String {
        switch self {
        case let .github(repository, _): "GitHub · " + repository
        case let .manifest(url): url.host ?? "HTTPS"
        }
    }
}

public struct AppRelease: Codable, Equatable, Sendable {
    public let version: String
    public let url: URL
    public let size: Int
    public let sha256: String?

    public init(version: String, url: URL, size: Int, sha256: String?) {
        self.version = version
        self.url = url
        self.size = size
        self.sha256 = sha256
    }
}

public struct PackageReceipt: Codable, Equatable, Sendable {
    public let sha256: String
    public let size: Int
    public let metadata: AppMetadata
    public let verifiedAt: Date

    public init(sha256: String, size: Int, metadata: AppMetadata, verifiedAt: Date) {
        self.sha256 = sha256
        self.size = size
        self.metadata = metadata
        self.verifiedAt = verifiedAt
    }
}

public struct UpdateBinding: Codable, Equatable, Sendable {
    public let generation: UUID
    public let source: UpdateSource
    public var release: AppRelease?
    public var checkedAt: Date?
    public var lastError: String?
    public var package: PackageReceipt?
    public var notifiedVersion: String?

    public init(source: UpdateSource) {
        self.source = source
        generation = UUID()
    }
}

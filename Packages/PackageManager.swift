import Foundation
import FriendStoreRegistry
#if canImport(CryptoKit)
import CryptoKit
#else
internal import COpenSSL
#endif

public enum PackageDigest {
    public static func sha256(_ data: Data) -> String {
        #if canImport(CryptoKit)
        let bytes = Array(SHA256.hash(data: data))
        #else
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = data.withUnsafeBytes { SHA256($0.bindMemory(to: UInt8.self).baseAddress, $0.count, &bytes) }
        #endif
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    public static func valid(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

public actor PackageManager {
    public static let maximumSize = 96 * 1024 * 1024
    #if os(iOS)
    public static let shared = PackageManager(directory: URL.cachesDirectory.appendingPathComponent("FriendStorePackages"))
    #endif
    private let directory: URL
    private let transport: any HTTPSFetching
    // Directory enumeration can return a different URL representation on Darwin.
    // All temporary entries are direct children with unique names in this cache.
    private var active = Set<String>()
    private let fm = FileManager.default

    public init(directory: URL, transport: any HTTPSFetching = HTTPSClient()) {
        self.directory = directory
        self.transport = transport
    }

    public func obtain(_ release: AppRelease, bundleID: String) async throws -> PackageReceipt {
        guard let expected = release.sha256, PackageDigest.valid(expected) else { throw PackageError.checksum }
        guard (1...Self.maximumSize).contains(release.size) else { throw PackageError.size }
        guard HTTPSClient.permitted(release.url) else { throw PackageError.insecureURL }
        try maintain()
        try Task.checkCancellation()
        let destination = cacheURL(expected)
        if (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) == release.size,
           let data = try? Data(contentsOf: destination, options: .mappedIfSafe), PackageDigest.sha256(data) == expected {
            return try receipt(data, release: release, digest: expected, bundleID: bundleID)
        }
        let temp = directory.appendingPathComponent(UUID().uuidString + ".partial")
        guard fm.createFile(atPath: temp.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        active.insert(temp.lastPathComponent)
        defer { active.remove(temp.lastPathComponent); try? fm.removeItem(at: temp) }
        try Task.checkCancellation()
        _ = try await transport.fetch(release.url, limit: release.size, into: temp, timeout: 120)
        try Task.checkCancellation()
        guard try temp.resourceValues(forKeys: [.fileSizeKey]).fileSize == release.size else { throw PackageError.size }
        let data = try Data(contentsOf: temp, options: .mappedIfSafe)
        guard PackageDigest.sha256(data) == expected else { throw PackageError.checksum }
        let verified = try receipt(data, release: release, digest: expected, bundleID: bundleID)
        try Task.checkCancellation()
        if fm.fileExists(atPath: destination.path) { try data.write(to: destination, options: .atomic) }
        else { try fm.moveItem(at: temp, to: destination) }
        try maintain(keeping: destination)
        return verified
    }

    private func receipt(_ data: Data, release: AppRelease, digest: String, bundleID: String) throws -> PackageReceipt {
        let info = try MetadataImport.ipa(data).metadata
        guard info.bundleID == bundleID, let actual = AppVersion(info.version), actual == AppVersion(release.version) else {
            throw PackageError.identity
        }
        return PackageReceipt(sha256: digest, size: release.size, metadata: info, verifiedAt: .now)
    }

    public func importIPA(_ url: URL) throws -> PackageReceipt {
        guard url.pathExtension.lowercased() == "ipa" else { throw RegistryError.format }
        let data = try MetadataImport.fileBytes(url)
        let info = try MetadataImport.ipa(data).metadata
        guard AppVersion(info.version) != nil else { throw PackageError.identity }
        let digest = PackageDigest.sha256(data)
        try maintain()
        let file = cacheURL(digest)
        try data.write(to: file, options: .atomic)
        try maintain(keeping: file)
        return PackageReceipt(sha256: digest, size: data.count, metadata: info, verifiedAt: .now)
    }

    public func verifiedBytes(_ receipt: PackageReceipt) throws -> Data {
        guard PackageDigest.valid(receipt.sha256), (1...Self.maximumSize).contains(receipt.size) else { throw PackageError.checksum }
        let file = cacheURL(receipt.sha256)
        guard (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) == receipt.size else { throw PackageError.unavailable }
        let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
        guard bytes.count == receipt.size, PackageDigest.sha256(bytes) == receipt.sha256 else { throw PackageError.checksum }
        return bytes
    }

    public func export(_ receipt: PackageReceipt) throws -> URL {
        _ = try verifiedBytes(receipt)
        return cacheURL(receipt.sha256)
    }

    // Keep a private, independent copy while a system activity reads the file.
    public func makeHandoffCopy(_ receipt: PackageReceipt) throws -> URL {
        let source = try export(receipt)
        let target = directory.appendingPathComponent(UUID().uuidString + ".handoff", isDirectory: true)
        try fm.createDirectory(at: target, withIntermediateDirectories: false)
        let file = target.appendingPathComponent("FriendStore-Package.ipa")
        do {
            try fm.copyItem(at: source, to: file)
            active.insert(target.lastPathComponent)
            return file
        } catch {
            try? fm.removeItem(at: target)
            throw error
        }
    }

    public func releaseHandoffCopy(_ file: URL) {
        let target = file.deletingLastPathComponent()
        let name = target.lastPathComponent
        guard target.pathExtension == "handoff", active.remove(name) != nil else { return }
        try? fm.removeItem(at: directory.appendingPathComponent(name, isDirectory: true))
    }

    private func cacheURL(_ hash: String) -> URL { directory.appendingPathComponent(hash + ".ipa") }

    public func maintain(keeping retained: URL? = nil) throws {
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let files = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
        var packages: [(URL, Int, Date)] = []
        for url in files where !active.contains(url.lastPathComponent) {
            if url.pathExtension == "partial" || url.pathExtension == "handoff" { try fm.removeItem(at: url) }
            else if url.pathExtension == "ipa" {
                let values = try url.resourceValues(forKeys: keys)
                packages.append((url, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast))
            }
        }
        var bytes = 0
        let retainedName = retained?.lastPathComponent
        let order = packages.sorted {
            if ($0.0.lastPathComponent == retainedName) != ($1.0.lastPathComponent == retainedName) {
                return $0.0.lastPathComponent == retainedName
            }
            return $0.2 > $1.2
        }
        for (url, size, date) in order {
            if url.lastPathComponent != retainedName && (bytes + size > 2 * Self.maximumSize || date.timeIntervalSinceNow < -7 * 86_400) {
                try fm.removeItem(at: url)
            } else { bytes += size }
        }
    }
}

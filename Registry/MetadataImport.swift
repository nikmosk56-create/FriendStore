import Foundation
import FriendStoreProfiles

public struct ImportedMetadata: Sendable {
    public var metadata: AppMetadata
    public let bundlePattern: String?

    public func confirm(name: String, bundleID: String, version: String) throws -> AppMetadata {
        if let pattern = bundlePattern {
            let matches = pattern.hasSuffix("*")
                ? bundleID.hasPrefix(String(pattern.dropLast()))
                : pattern == bundleID
            guard matches else { throw RegistryError.mismatch }
        }
        var confirmed = metadata
        confirmed.name = name
        confirmed.bundleID = bundleID
        confirmed.version = version
        return confirmed
    }
}

public enum MetadataImport {
    public static func read(_ url: URL) throws -> ImportedMetadata {
        let data = try fileBytes(url)
        let ext = url.pathExtension.lowercased()
        if ext == "ipa" { return try ipa(data) }
        let fields = try ProfileMetadata.importFields(data)
        let id = fields.bundlePattern.flatMap { $0.contains("*") ? nil : $0 } ?? ""
        let metadata = AppMetadata(name: id, bundleID: id, source: .profile,
                                   creation: fields.metadata.creation, expiration: fields.metadata.expiration)
        return ImportedMetadata(metadata: metadata, bundlePattern: fields.bundlePattern)
    }

    public static func fileBytes(_ url: URL) throws -> Data {
        #if os(iOS) || os(macOS)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        #endif
        let ext = url.pathExtension.lowercased()
        let limit: Int
        switch ext {
        case "ipa": limit = 96 * 1024 * 1024
        case "mobileprovision": limit = 4 * 1024 * 1024
        default: throw RegistryError.format
        }
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw RegistryError.format }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let length = try handle.seekToEnd()
        guard length <= limit else { throw RegistryError.size }
        try handle.seek(toOffset: 0)
        var data = Data()
        data.reserveCapacity(Int(length))
        while let chunk = try handle.read(upToCount: 256 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            guard data.count + chunk.count <= limit else { throw RegistryError.size }
            data.append(chunk)
        }
        return data
    }

    public static func ipa(_ data: Data) throws -> ImportedMetadata {
        let archive = try IPAArchive(data)
        struct Info: Decodable {
            let CFBundleIdentifier: String
            let CFBundleDisplayName: String?
            let CFBundleName: String?
            let CFBundleShortVersionString: String?
            let CFBundlePackageType: String?
        }
        guard let plist = try archive.metadataFile("Info.plist", limit: 512 * 1024),
              let info = try? PropertyListDecoder().decode(Info.self, from: plist),
              info.CFBundlePackageType == nil || info.CFBundlePackageType == "APPL",
              !info.CFBundleIdentifier.isEmpty else { throw RegistryError.archive }
        let profile = try archive.metadataFile("embedded.mobileprovision", limit: 4 * 1024 * 1024)
            .map(ProfileMetadata.importFields)
        let metadata = AppMetadata(name: info.CFBundleDisplayName ?? info.CFBundleName ?? info.CFBundleIdentifier,
                                   bundleID: info.CFBundleIdentifier, version: info.CFBundleShortVersionString ?? "",
                                   source: .ipa, creation: profile?.metadata.creation, expiration: profile?.metadata.expiration)
        let imported = ImportedMetadata(metadata: metadata, bundlePattern: profile?.bundlePattern)
        _ = try imported.confirm(name: metadata.name, bundleID: metadata.bundleID, version: metadata.version)
        return imported
    }
}

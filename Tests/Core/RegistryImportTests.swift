import Foundation
@testable import FriendStoreRegistry
import XCTest

private struct ZIPItem {
    let path: String
    let data: Data
    var mode = 0x8000

    init(_ path: String, _ data: Data, mode: Int = 0x8000) {
        self.path = path
        self.data = data
        self.mode = mode
    }
}

// Stored ZIP fixture with real local headers, CRCs, offsets and central directory.
private func storedArchive(_ items: [ZIPItem]) -> Data {
    func le(_ value: Int, _ count: Int) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) })
    }
    var body = Data(), directory = Data()
    for item in items {
        let name = Data(item.path.utf8)
        let crc = ~item.data.reduce(UInt32.max) { previous, byte in
            var next = previous ^ UInt32(byte)
            for _ in 0..<8 { next = next & 1 == 0 ? next >> 1 : (next >> 1) ^ 0xedb88320 }
            return next
        }
        let offset = body.count
        let common = le(20, 2) + Data(repeating: 0, count: 8) + le(Int(crc), 4)
        let sizes = le(item.data.count, 4) + le(item.data.count, 4) + le(name.count, 2) + le(0, 2)
        body += le(0x04034b50, 4) + common + sizes + name + item.data
        directory += le(0x02014b50, 4) + le(0x0314, 2) + common + sizes
        directory += Data(repeating: 0, count: 6) + le(item.mode << 16, 4) + le(offset, 4) + name
    }
    let end = le(0x06054b50, 4) + le(0, 4) + le(items.count, 2) + le(items.count, 2)
    return body + directory + end + le(directory.count, 4) + le(body.count, 4) + le(0, 2)
}

final class RegistryImportTests: XCTestCase {
    let infoPath = "Payload/Demo.app/Info.plist"

    func info() throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "org.demo",
            "CFBundleShortVersionString": "2", "CFBundleDisplayName": "Demo"], format: .binary, options: 0)
    }

    // A synthetic CMS SignedData structure containing a binary plist, without personal data.
    func profile(_ pattern: String) throws -> Data {
        func tlv(_ tag: UInt8, _ data: Data) -> Data {
            var header = Data([tag])
            if data.count < 128 { header.append(UInt8(data.count)) }
            else { header += Data([0x82, UInt8(data.count >> 8), UInt8(truncatingIfNeeded: data.count)]) }
            return header + data
        }
        let plist = try PropertyListSerialization.data(fromPropertyList: [
            "CreationDate": Date(timeIntervalSince1970: 1234), "ExpirationDate": Date(timeIntervalSince1970: 123456),
            "Entitlements": ["application-identifier": "TEST." + pattern]
        ], format: .binary, options: 0)
        let oid = Data([6,9,42,134,72,134,247,13,1,7])
        let content = tlv(0x30, oid + Data([1]) + tlv(0xa0, tlv(4, plist)))
        let fields = Data([2,1,1,0x31,0]) + content + Data([0x31,0])
        return tlv(0x30, oid + Data([2]) + tlv(0xa0, tlv(0x30, fields)))
    }

    func testIPASelectsOnlyTopLevelAppProfileAndAllowsUnsignedIPA() throws {
        let items = [ZIPItem(infoPath, try info()), ZIPItem("Payload/Demo.app/PlugIns/Widget.appex/embedded.mobileprovision", Data([1]))]
        let unsigned = try MetadataImport.ipa(storedArchive(items))
        XCTAssertNil(unsigned.metadata.expiration)
        let imported = try MetadataImport.ipa(storedArchive(items + [ZIPItem("Payload/Demo.app/embedded.mobileprovision", try profile("org.*"))]))
        XCTAssertEqual(imported.metadata.source, .ipa)
        XCTAssertEqual(imported.metadata.name, "Demo")
        XCTAssertEqual(imported.metadata.bundleID, "org.demo")
        XCTAssertEqual(imported.metadata.version, "2")
        XCTAssertEqual(imported.metadata.expiration, Date(timeIntervalSince1970: 123456))
    }

    func testImportsDeflatedIPAFromFile() throws {
        // Python zipfile ZIP_DEFLATED, binary Info.plist for org.demo.
        let bytes = try XCTUnwrap(Data(base64Encoded: "UEsDBBQAAAAIAKNOgV0HfQm+OgAAAEwAAAAbAAAAUGF5bG9hZC9EZW1vLmFwcC9JbmZvLnBsaXN0SyrIySwuMTC4yMgULyDk7OZUmpeSk+qZkppXkpmWmVoUkV+UrpeSmpvPwa3AAAaMjBCagZkBFWgCAFBLAQIUAxQAAAAIAKNOgV0HfQm+OgAAAEwAAAAbAAAAAAAAAAAAAACAAQAAAABQYXlsb2FkL0RlbW8uYXBwL0luZm8ucGxpc3RQSwUGAAAAAAEAAQBJAAAAcwAAAAAA"))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".ipa")
        defer { try? FileManager.default.removeItem(at: url) }
        try bytes.write(to: url)
        XCTAssertEqual(try MetadataImport.read(url).metadata.bundleID, "org.demo")
    }

    func testStandaloneProfileNeedsConcreteWildcardIdentity() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mobileprovision")
        defer { try? FileManager.default.removeItem(at: url) }
        try profile("org.*").write(to: url)
        let imported = try MetadataImport.read(url)
        XCTAssertEqual(imported.metadata.bundleID, "")
        XCTAssertEqual(try imported.confirm(name: "Demo", bundleID: "org.demo", version: "").source, .profile)
        XCTAssertThrowsError(try imported.confirm(name: "Demo", bundleID: "xyz.demo", version: ""))
    }

    func testRejectsMalformedDirectoryChecksumAndProfile() throws {
        let file = ZIPItem(infoPath, try info())
        let valid = storedArchive([file])
        XCTAssertThrowsError(try MetadataImport.ipa(Data(valid.dropLast())))
        var corrupt = valid
        corrupt[30 + infoPath.utf8.count] ^= 1
        XCTAssertThrowsError(try MetadataImport.ipa(corrupt))
        for contents in [Data("not CMS".utf8), try profile("other.app")] {
            XCTAssertThrowsError(try MetadataImport.ipa(storedArchive([file, ZIPItem("Payload/Demo.app/embedded.mobileprovision", contents)])))
        }
    }

    func testRejectsAmbiguousPathsLinksAndSize() throws {
        let file = ZIPItem(infoPath, try info())
        for extra in [ZIPItem("../ignored", Data()), ZIPItem("Payload/demo.app/info.plist", Data()),
                      ZIPItem("Payload/Demo.app/link", Data(), mode: 0xa000),
                      ZIPItem("Payload/Second.app/Info.plist", try info()),
                      ZIPItem("Payload/Demo.app/Info.plist/child", Data())] {
            XCTAssertThrowsError(try MetadataImport.ipa(storedArchive([file, extra])))
        }
        let archive = try IPAArchive(storedArchive([file]))
        XCTAssertThrowsError(try archive.metadataFile("Info.plist", limit: 5))
    }
}

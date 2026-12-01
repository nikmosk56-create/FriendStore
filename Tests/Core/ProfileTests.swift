import Foundation
@testable import FriendStoreProfiles
import XCTest

final class ProfileTests: XCTestCase {
    private let creation = Date(timeIntervalSince1970: 1_750_000_000)
    private var expiry: Date { creation.addingTimeInterval(7 * 86_400) }
    private let signedData = Data([6, 9, 42, 134, 72, 134, 247, 13, 1, 7, 2])
    private let idData = Data([6, 9, 42, 134, 72, 134, 247, 13, 1, 7, 1])

    private func tlv(_ tag: UInt8, _ bytes: Data) -> Data {
        if bytes.count < 128 { return Data([tag, UInt8(bytes.count)]) + bytes }
        return Data([tag, 0x82, UInt8(bytes.count >> 8), UInt8(bytes.count & 255)]) + bytes
    }

    private func plist(_ fields: [String: Any], _ format: PropertyListSerialization.PropertyListFormat = .xml) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: fields, format: format, options: 0)
    }

    private func envelope(_ octets: Data, type: Data? = nil) -> Data {
        let encapsulated = tlv(0x30, (type ?? idData) + tlv(0xa0, octets))
        let signed = tlv(0x30, Data([2, 1, 1, 0x31, 0]) + encapsulated + Data([0x31, 0]))
        return tlv(0x30, signedData + tlv(0xa0, signed))
    }

    private var fields: [String: Any] {
        ["CreationDate": creation, "ExpirationDate": expiry, "Entitlements": ["ignored": true]]
    }

    func testReadsOnlyDatesFromXMLAndBinaryPlists() throws {
        for format in [PropertyListSerialization.PropertyListFormat.xml, .binary] {
            let profile = try ProfileMetadata.decode(envelope(tlv(4, plist(fields, format))))
            XCTAssertEqual(profile.creation, creation)
            XCTAssertEqual(profile.expiration, expiry)
        }
    }

    func testReadsConstructedIndefiniteOctets() throws {
        let data = try plist(fields)
        let content = Data([0x24, 0x80]) + tlv(4, data.prefix(12)) + tlv(4, data.dropFirst(12)) + Data([0, 0])
        XCTAssertEqual(try ProfileMetadata.decode(envelope(content)).expiration, expiry)
    }

    func testRejectsTruncationWrongContentTypeAndUnwrappedPlist() throws {
        let payload = try plist(fields)
        let octets = tlv(4, payload)
        let wrapper = envelope(octets)
        for bad in [payload, wrapper.dropLast(), wrapper + Data([0]), envelope(octets, type: signedData),
                    envelope(tlv(5, payload)), Data([48, 0x80]), Data([4, 0x80, 0, 0])] {
            XCTAssertThrowsError(try ProfileMetadata.decode(bad)) { XCTAssertEqual($0 as? ProfileError, .malformed) }
        }
    }

    func testBoundsSizeAndDepth() {
        var nested = Data([4, 0])
        for _ in 0..<40 { nested = tlv(0x24, nested) }
        for bad in [Data(), Data(repeating: 0, count: ProfileMetadata.sizeLimit + 1), envelope(nested)] {
            XCTAssertThrowsError(try ProfileMetadata.decode(bad))
        }
    }

    func testRejectsMissingWronglyTypedAndReversedDates() throws {
        for values: [String: Any] in [["CreationDate": creation],
                                      ["CreationDate": creation, "ExpirationDate": "tomorrow"],
                                      ["CreationDate": expiry, "ExpirationDate": creation],
                                      ["CreationDate": expiry, "ExpirationDate": expiry]] {
            let data = try envelope(tlv(4, plist(values)))
            XCTAssertThrowsError(try ProfileMetadata.decode(data)) { XCTAssertEqual($0 as? ProfileError, .malformed) }
        }
    }

    func testRemainingTimeAndDateBoundaries() throws {
        let profile = try ProfileMetadata.decode(envelope(tlv(4, plist(fields))))
        XCTAssertEqual(profile.remaining(at: creation), 7 * 86_400)
        XCTAssertEqual(profile.remaining(at: expiry.addingTimeInterval(1)), 0)
        XCTAssertTrue(profile.status(at: creation.addingTimeInterval(-1)).contains("не наступила"))
        XCTAssertTrue(profile.status(at: expiry.addingTimeInterval(-1)).contains("1 мин."))
        XCTAssertTrue(profile.status(at: expiry).contains("истёк"))
    }

    func testPlansOneReminderAndRecoversMissingPendingRequest() {
        let warning = expiry.addingTimeInterval(-86_400)
        func plan(_ now: Date, _ receipt: Date?, _ pending: Bool = false) -> ProfileReminder {
            ProfileReminder.plan(expiration: expiry, now: now, allowed: true, previousExpiration: receipt, hasPending: pending)
        }
        XCTAssertEqual(plan(creation, nil), .schedule(warning))
        XCTAssertEqual(plan(creation, expiry, true), .keep)
        XCTAssertEqual(plan(creation, expiry), .schedule(warning))
        XCTAssertEqual(plan(warning, nil), .notifyNow)
        XCTAssertEqual(plan(warning, expiry), .keep)
        XCTAssertEqual(plan(creation, creation, true), .schedule(warning))
        XCTAssertEqual(plan(expiry, expiry, true), .clear)
        XCTAssertEqual(ProfileReminder.plan(expiration: expiry, now: creation, allowed: false,
                                            previousExpiration: expiry, hasPending: true), .clear)
    }

    func testReportsMissingProfileInTestBundle() {
        XCTAssertThrowsError(try ProfileMetadata.readOwnProfile(in: Bundle(for: Self.self))) {
            XCTAssertEqual($0 as? ProfileError, .missing)
        }
    }
}

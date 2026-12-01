import Foundation

public enum ProfileError: String, LocalizedError, Codable, Equatable {
    case missing, unreadable, malformed

    public var errorDescription: String? {
        switch self {
        case .missing: "В комплекте приложения отсутствует embedded.mobileprovision."
        case .unreadable: "Не удалось прочитать встроенный профиль."
        case .malformed: "Некорректный или неподдерживаемый формат профиля."
        }
    }
}

public struct ProfileMetadata: Equatable, Sendable {
    public let creation: Date
    public let expiration: Date
    static let sizeLimit = 4 * 1024 * 1024

    public func remaining(at now: Date) -> TimeInterval {
        max(0, expiration.timeIntervalSince(now))
    }

    public func status(at now: Date) -> String {
        if now < creation { return "Дата начала действия ещё не наступила." }
        if now >= expiration { return "Срок профиля истёк." }
        let rounded = ceil(remaining(at: now) / 60)
        guard rounded < Double(Int.max) else { return "Срок окончания находится в далёком будущем." }
        let minutes = Int(rounded)
        return "Осталось \(minutes / 1440) дн. \((minutes / 60) % 24) ч. \(minutes % 60) мин."
    }

    public static func readOwnProfile(in bundle: Bundle = .main) throws -> Self {
        let url = bundle.bundleURL.appendingPathComponent("embedded.mobileprovision")
        let data: Data
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard let size, (1...sizeLimit).contains(size) else { throw ProfileError.malformed }
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch let error as ProfileError { throw error }
        catch {
            let issue = error as NSError
            if issue.domain == NSCocoaErrorDomain, [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(issue.code) {
                throw ProfileError.missing
            }
            throw ProfileError.unreadable
        }
        return try decode(data)
    }

    public static func decode(_ data: Data) throws -> Self {
        try importFields(data).metadata
    }

    public static func importFields(_ data: Data) throws -> (metadata: Self, bundlePattern: String?) {
        guard (1...sizeLimit).contains(data.count) else { throw ProfileError.malformed }
        let payload = try ProfileEnvelope.payload(data)
        struct Fields: Decodable {
            let CreationDate: Date
            let ExpirationDate: Date
            // Only the application identifier is requested from Entitlements.
            struct EntitlementsFields: Decodable {
                let identifier: String?
                enum CodingKeys: String, CodingKey { case identifier = "application-identifier" }
            }
            let Entitlements: EntitlementsFields?
        }
        guard let fields = try? PropertyListDecoder().decode(Fields.self, from: payload),
              fields.CreationDate.timeIntervalSinceReferenceDate.isFinite,
              fields.ExpirationDate.timeIntervalSinceReferenceDate.isFinite,
              fields.CreationDate < fields.ExpirationDate else { throw ProfileError.malformed }
        let segments = fields.Entitlements?.identifier?.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let pattern = segments?.count == 2 ? segments.map { String($0[1]) } : nil
        return (Self(creation: fields.CreationDate, expiration: fields.ExpirationDate), pattern)
    }
}

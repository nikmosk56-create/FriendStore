import Foundation

public enum ProfileError: LocalizedError, Equatable {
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
    static let warningInterval: TimeInterval = 24 * 3600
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
        guard (1...sizeLimit).contains(data.count) else { throw ProfileError.malformed }
        let payload = try ProfileEnvelope.payload(data)
        struct Fields: Decodable {
            let CreationDate: Date
            let ExpirationDate: Date
        }
        guard let fields = try? PropertyListDecoder().decode(Fields.self, from: payload),
              fields.CreationDate.timeIntervalSinceReferenceDate.isFinite,
              fields.ExpirationDate.timeIntervalSinceReferenceDate.isFinite,
              fields.CreationDate < fields.ExpirationDate else { throw ProfileError.malformed }
        return Self(creation: fields.CreationDate, expiration: fields.ExpirationDate)
    }
}

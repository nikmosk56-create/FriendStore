import Foundation

enum ProfileReminder: Equatable {
    case clear, keep, notifyNow, schedule(Date)

    static func plan(expiration: Date, now: Date, allowed: Bool,
                     previousExpiration: Date?, hasPending: Bool) -> Self {
        guard allowed, now < expiration else { return .clear }
        let warning = expiration.addingTimeInterval(-ProfileMetadata.warningInterval)
        if previousExpiration == expiration, hasPending || warning <= now { return .keep }
        return warning > now ? .schedule(warning) : .notifyNow
    }
}

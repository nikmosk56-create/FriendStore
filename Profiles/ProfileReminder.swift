import Foundation

public enum ProfileReminder: Equatable, Sendable {
    case clear, keep, notifyNow, schedule(Date)

    public static func plan(expiration: Date, now: Date, allowed: Bool,
                     previousExpiration: Date?, hasPending: Bool, leadTime: TimeInterval = 86_400) -> Self {
        guard allowed, now < expiration else { return .clear }
        let warning = expiration.addingTimeInterval(-leadTime)
        if previousExpiration == expiration, hasPending || warning <= now { return .keep }
        return warning > now ? .schedule(warning) : .notifyNow
    }
}

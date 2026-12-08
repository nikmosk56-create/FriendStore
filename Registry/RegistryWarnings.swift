import Foundation
import FriendStoreProfiles

struct RegistryWarning: Equatable, Sendable {
    let id: String
    let name: String
    let expiration: Date
    let hours: Int
    var trigger: Date { expiration.addingTimeInterval(Double(-hours * 3600)) }
}

enum RegistryWarnings {
    static let legacyID = "org.friendstore.core.profile-expiry"
    static let prefix = "org.friendstore.registry."
    static func managed(_ id: String) -> Bool { id == legacyID || id.hasPrefix(prefix) }

    static func identifier(_ entry: RegistryEntry, hours: Int) -> String {
        entry.id == RegistryStore.ownID && hours == 24 ? legacyID : "\(prefix)\(entry.id.uuidString).\(hours)"
    }

    // Use the native Date epoch so fractional deadlines survive a notification round trip.
    static func restoreReceipt(id: String, timestamp: Double, entries: [String: Date],
                               receipts: inout [String: Date]) {
        let deadline = Date(timeIntervalSinceReferenceDate: timestamp)
        if entries[id] == deadline { receipts[id] = deadline }
    }

    static func selected(_ state: RegistrySnapshot, now: Date) -> [RegistryWarning] {
        var warnings: [RegistryWarning] = []
        for entry in state.entries {
            guard entry.profileError != .unreadable, let end = entry.observedExpiry ?? entry.metadata.expiration, end > now else { continue }
            let crossed = state.thresholds.filter { end.timeIntervalSince(now) <= Double($0 * 3600) }.min()
            for hours in state.thresholds {
                let id = identifier(entry, hours: hours)
                let warning = RegistryWarning(id: id, name: entry.metadata.name, expiration: end, hours: hours)
                if warning.trigger > now || hours == crossed { warnings.append(warning) }
            }
        }
        return warnings.sorted { ($0.trigger, $0.id) < ($1.trigger, $1.id) }
    }
}

#if os(iOS)
import UserNotifications

actor RegistryWarningCenter {
    static let shared = RegistryWarningCenter()
    private var tail: Task<String, Error>?

    // Re-read the latest committed snapshot after every preceding reconciliation.
    func sync() async throws -> String {
        let preceding = tail
        let task = Task {
            _ = await preceding?.result
            return try await Self.apply(RegistryStore.shared.snapshot())
        }
        tail = task
        return try await task.value
    }

    private static func apply(_ snapshot: RegistrySnapshot) async throws -> String {
        let state = RegistrySnapshot(entries: snapshot.entries.filter(\.managed), thresholds: snapshot.thresholds)
        let center = UNUserNotificationCenter.current()
        let permission = await center.notificationSettings().authorizationStatus
        let allowed = [.authorized, .provisional, .ephemeral].contains(permission)
        let pendingRequests = await center.pendingNotificationRequests()
        let deliveredRequests = await center.deliveredNotifications().map { $0.request }
        let pending = Set(pendingRequests.map(\.identifier))
        let delivered = Set(deliveredRequests.map(\.identifier))
        let now = Date()
        let defaults = UserDefaults.standard
        let key = "RegistryWarningReceipts"
        var receipts = defaults.dictionary(forKey: key) as? [String: Date] ?? [:]
        if let old = defaults.object(forKey: "ProfileReminderExpiration") as? Date {
            receipts[RegistryWarnings.legacyID] = receipts[RegistryWarnings.legacyID] ?? old
            defaults.set(receipts, forKey: key)
            defaults.removeObject(forKey: "ProfileReminderExpiration")
        }
        var active: [String: Date] = [:]
        for entry in state.entries {
            guard let end = entry.observedExpiry ?? entry.metadata.expiration, end > now else { continue }
            for hours in [48, 24, 6] { active[RegistryWarnings.identifier(entry, hours: hours)] = end }
        }
        // Reconstruct the receipt if the process stopped between add() and saving UserDefaults.
        for request in deliveredRequests + pendingRequests where RegistryWarnings.managed(request.identifier) {
            if let timestamp = request.content.userInfo["expiration"] as? Double {
                RegistryWarnings.restoreReceipt(id: request.identifier, timestamp: timestamp, entries: active, receipts: &receipts)
            }
        }
        let preserved = Set(state.entries.filter { $0.profileError == .unreadable }.flatMap { entry in
            state.thresholds.map { RegistryWarnings.identifier(entry, hours: $0) }
        }).filter { allowed && (pending.contains($0) || delivered.contains($0)) }
        let selected = allowed ? RegistryWarnings.selected(state, now: now) : []
        let current = Dictionary(uniqueKeysWithValues: selected.map { ($0.id, $0.expiration) })
        let candidates = selected.filter { warning in
            warning.trigger > now || pending.contains(warning.id) || receipts[warning.id] != warning.expiration
        }
        // Leave slots for diagnostics and other requests already in the system.
        let capacity = max(0, 64 - pending.filter { !RegistryWarnings.managed($0) || preserved.contains($0) }.count)
        let planned = candidates.prefix(capacity)
        let wanted = Set(planned.map(\.id))
        let obsolete = pending.filter { RegistryWarnings.managed($0) && !wanted.contains($0) && !preserved.contains($0) }
        center.removePendingNotificationRequests(withIdentifiers: Array(obsolete))
        let stale = delivered.filter { RegistryWarnings.managed($0) && !preserved.contains($0) && (current[$0] == nil || receipts[$0] != current[$0]) }
        center.removeDeliveredNotifications(withIdentifiers: Array(stale))
        // Retain already issued receipts for live profiles even when a threshold is toggled off.
        receipts = receipts.filter { active[$0.key] == $0.value && !obsolete.contains($0.key) }
        defaults.set(receipts, forKey: key)
        for warning in planned {
            try Task.checkCancellation()
            let plan = ProfileReminder.plan(expiration: warning.expiration, now: now, allowed: allowed,
                                            previousExpiration: receipts[warning.id], hasPending: pending.contains(warning.id),
                                            leadTime: Double(warning.hours * 3600))
            guard plan != .keep, plan != .clear else { continue }
            let content = UNMutableNotificationContent()
            content.userInfo = ["expiration": warning.expiration.timeIntervalSinceReferenceDate]
            content.title = "Истекает срок профиля"
            content.body = "\(warning.name) · до \(warning.expiration.formatted(date: .numeric, time: .shortened))"
            var trigger: UNCalendarNotificationTrigger?
            if case let .schedule(date) = plan {
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = .gmt
                let parts = calendar.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second], from: date)
                trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            }
            try await center.add(UNNotificationRequest(identifier: warning.id, content: content, trigger: trigger))
            receipts[warning.id] = warning.expiration
            defaults.set(receipts, forKey: key)
        }
        if !allowed { return "Уведомления не разрешены." }
        if state.thresholds.isEmpty { return "Предупреждения выключены." }
        if candidates.count > capacity { return "Очередь iOS заполнена. Остальные сроки будут пересмотрены при следующей проверке." }
        return "Расписание предупреждений проверено."
    }
}
#endif

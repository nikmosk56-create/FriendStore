import Foundation
import FriendStoreKit
import FriendStoreModels
import FriendStoreProfiles

public struct RegistryChecks: Sendable {
    #if os(iOS)
    public static let shared = RegistryChecks(store: .shared, journal: .shared) {
        try await RegistryWarningCenter.shared.sync()
    }

    public static func updateWarnings() async throws -> String { try await RegistryWarningCenter.shared.sync() }
    #endif

    let store: RegistryStore
    let journal: OperationRunner
    let reconcile: @Sendable () async throws -> String

    public func own(source: LaunchSource) async throws -> ProfileCheck {
        try await journal.check(.ownProfile, source: source, entryID: RegistryStore.ownID) {
            let (state, result) = try await store.check(all: false)
            let warning = await warningResult()
            let check = ProfileCheck(result: result, reminder: warning.detail)
            let observation = observedChange(in: state)
            switch result {
            case .success(let profile):
                return (check, StageResult(warning.outcome, "\(profile.status(at: .now)) \(warning.detail)\(observation)"))
            case .failure(let error): return (check, StageResult(.failure, error.localizedDescription + observation))
            }
        }
    }

    public func all(source: LaunchSource) async throws -> String {
        try await journal.check(.registry, source: source) {
            let (state, own) = try await store.check(all: true)
            let now = Date()
            let visible = state.entries.filter(\.managed)
            let counts = Dictionary(grouping: visible) { $0.status(at: now) }
            let warning = await warningResult()
            var text = "Проверено записей: \(visible.count). Истекают: \(counts[.expiring]?.count ?? 0). Истекли: \(counts[.expired]?.count ?? 0). Без профиля: \(counts[.missing]?.count ?? 0)."
            var outcome = warning.outcome
            if case let .failure(error) = own {
                text += " FriendStore: \(error.localizedDescription)"
                outcome = .failure
            }
            text += " \(warning.detail)" + observedChange(in: state)
            return (text, StageResult(outcome, text))
        }
    }

    private func observedChange(in state: RegistrySnapshot) -> String {
        guard let own = state.entries.first(where: { $0.id == RegistryStore.ownID }),
              let event = own.ownUpdate, event.observedAt == own.checkedAt else { return "" }
        var detail = " " + event.summary
        if let operation = own.delivery, operation.phase == .installationConfirmed, operation.changedAt == own.checkedAt {
            detail += " " + operation.detail
        }
        return detail
    }

    private func warningResult() async -> StageResult {
        do { return StageResult(.success, try await reconcile()) }
        catch { return StageResult(.failure, "Ошибка планирования уведомлений. \(error.localizedDescription)") }
    }
}

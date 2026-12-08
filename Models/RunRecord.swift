import Foundation

public enum OperationKind: String, Codable, Sendable {
    case control, storage, https, combined, ownProfile, registry, updateCheck, packageDownload, packageDelivery, provider

    public var isWorkflow: Bool {
        switch self {
        case .control, .storage, .https, .combined: false
        default: true
        }
    }

    public var title: String {
        switch self {
        case .control: "Контрольная операция"
        case .storage: "Локальное хранилище"
        case .https: "HTTPS-соединение"
        case .combined: "Комплексный тест"
        case .ownProfile: "Профиль FriendStore"
        case .registry: "Проверка реестра"
        case .updateCheck: "Проверка обновлений"
        case .provider: "Операция SideInstaller"
        case .packageDelivery: "Передача пакета"
        case .packageDownload: "Загрузка обновления"
        }
    }
}

public enum LaunchSource: String, Codable, Sendable {
    case application, appIntent

    public var title: String {
        switch self {
        case .application: "Приложение"
        case .appIntent: "App Intent"
        }
    }
}

public enum RunOutcome: String, Codable, Sendable {
    case running, success, failure, busy, timedOut, cancelled, interrupted, skipped

    public var title: String {
        switch self {
        case .running: "Выполняется"
        case .success: "Успешно"
        case .failure: "Ошибка"
        case .busy: "Занято"
        case .timedOut: "Время истекло"
        case .cancelled: "Отменено"
        case .interrupted: "Завершение не зафиксировано"
        case .skipped: "Пропущено"
        }
    }
}

public struct RunRecord: Codable, Identifiable, Sendable, Equatable {
    public let id: UUID
    public let kind: OperationKind
    public let source: LaunchSource
    public let startedAt: Date
    public var finishedAt: Date?
    public var durationMilliseconds: Double?
    public var outcome: RunOutcome
    public var detail: String
    // Absent in 0.0.1 journals and in calls rejected before a stage starts.
    public var registryEntryID: UUID?
    public var stages: [StageRecord]?

    public init(kind: OperationKind, source: LaunchSource) {
        id = UUID()
        self.kind = kind
        self.source = source
        startedAt = Date()
        outcome = .running
        detail = "Начало операции записано."
    }
}

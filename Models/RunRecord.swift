import Foundation

public enum OperationKind: String, Codable, Sendable {
    case control, storage, https

    public var title: String {
        switch self {
        case .control: "Контрольная операция"
        case .storage: "Локальное хранилище"
        case .https: "HTTPS-соединение"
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
    case running, success, failure, busy, timedOut, cancelled, interrupted

    public var title: String {
        switch self {
        case .running: "Выполняется"
        case .success: "Успешно"
        case .failure: "Ошибка"
        case .busy: "Занято"
        case .timedOut: "Время истекло"
        case .cancelled: "Отменено"
        case .interrupted: "Завершение не зафиксировано"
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

    public init(kind: OperationKind, source: LaunchSource) {
        id = UUID()
        self.kind = kind
        self.source = source
        startedAt = Date()
        outcome = .running
        detail = "Начало операции записано."
    }
}

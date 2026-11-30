import Foundation

public enum ProbeStage: String, Codable, Sendable {
    case control, protectedData, fileWrite, fileRead, fileDelete, networkPath, https

    public var title: String {
        switch self {
        case .control: "Проверка JSON"
        case .protectedData: "Защищённые данные"
        case .fileWrite: "Запись файла"
        case .fileRead: "Чтение и сверка"
        case .fileDelete: "Удаление файла"
        case .networkPath: "Сетевой путь и Wi-Fi"
        case .https: "HTTPS HEAD"
        }
    }
}

public struct PathSample: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        case satisfied, unsatisfied, requiresConnection, unknown

        public var title: String {
            switch self {
            case .satisfied: "доступен"
            case .unsatisfied: "недоступен"
            case .requiresConnection: "требует подключения"
            case .unknown: "неизвестен"
            }
        }
    }

    public let status: Status
    public let interfaces: [String]
    public let isExpensive: Bool
    public let isConstrained: Bool

    public init(status: Status, interfaces: [String], isExpensive: Bool, isConstrained: Bool) {
        self.status = status
        self.interfaces = interfaces
        self.isExpensive = isExpensive
        self.isConstrained = isConstrained
    }
}

public struct StageResult: Codable, Equatable, Sendable {
    public let outcome: RunOutcome
    public let detail: String
    public var defaultPath: PathSample?
    public var wifiPath: PathSample?
    public var protectedDataAvailable: Bool?
    public var fileProtectionClass: String?
    public var httpStatus: Int?
    public var urlErrorCode: Int?

    public init(_ outcome: RunOutcome, _ detail: String) {
        self.outcome = outcome
        self.detail = detail
    }
}

public struct StageRecord: Codable, Equatable, Identifiable, Sendable {
    public let stage: ProbeStage
    public var id: ProbeStage { stage }
    public let startedAt: Date?
    public var durationMilliseconds: Double?
    public var result: StageResult

    public init(stage: ProbeStage, startedAt: Date?, result: StageResult) {
        self.stage = stage
        self.startedAt = startedAt
        self.result = result
    }
}

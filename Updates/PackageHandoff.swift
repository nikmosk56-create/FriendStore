import Foundation
import FriendStoreKit
import FriendStoreModels
import FriendStorePackages
import FriendStoreRegistry

public struct HandoffTicket: Identifiable, Sendable {
    public let id: UUID
    public let entryID: UUID
    public let file: URL
}

public enum ShareOutcome: Sendable {
    case completed, cancelled, failed(String)
}

public actor PackageHandoff {
    #if os(iOS)
    public static let shared = PackageHandoff(registry: .shared, packages: .shared, journal: .shared)
    #endif

    private let registry: RegistryStore
    private let packages: PackageManager
    private let journal: OperationRunner
    private let signer: any SigningProvider
    private var preparing = Set<UUID>()
    private var tickets: [UUID: HandoffTicket] = [:]

    init(registry: RegistryStore, packages: PackageManager, journal: OperationRunner,
         signer: any SigningProvider = ExternalProvider()) {
        self.registry = registry
        self.packages = packages
        self.journal = journal
        self.signer = signer
    }

    public func begin(_ entryID: UUID, package: PackageReceipt) async throws -> HandoffTicket {
        guard tickets[entryID] == nil, preparing.insert(entryID).inserted else { throw UpdateError.busy }
        defer { preparing.remove(entryID) }
        do {
            return try await journal.check(.packageDelivery, source: .application, entryID: entryID) {
                let ticket = try await self.prepare(entryID, package: package)
                return (ticket, StageResult(.success, "IPA \(package.metadata.version) повторно проверен. Выберите получателя в меню iOS."))
            }
        } catch {
            if let ticket = tickets.removeValue(forKey: entryID) {
                await packages.releaseHandoffCopy(ticket.file)
            }
            throw error
        }
    }

    private func prepare(_ entryID: UUID, package: PackageReceipt) async throws -> HandoffTicket {
        let attempt = try await registry.beginDelivery(entryID, package: package)
        do {
            let file = try await signer.prepareForExternalSigning(package, in: packages)
            let ticket = HandoffTicket(id: attempt.id, entryID: entryID, file: file)
            tickets[entryID] = ticket
            try await registry.moveDelivery(entryID, attempt: attempt.id, to: .awaitingSignature,
                                           detail: "Выберите получателя или сохраните IPA в «Файлы».")
            return ticket
        } catch {
            try await registry.moveDelivery(entryID, attempt: attempt.id, to: .failed, detail: error.localizedDescription)
            throw error
        }
    }

    public func finish(_ ticket: HandoffTicket, outcome: ShareOutcome, waitForResult: Bool = false) async throws {
        guard tickets[ticket.entryID]?.id == ticket.id else { return }
        // Keep the entry reserved until the result is saved; UIKit can dismiss twice.
        guard preparing.insert(ticket.entryID).inserted else { return }
        defer { preparing.remove(ticket.entryID) }
        do {
            try await journal.check(.packageDelivery, source: .application, entryID: ticket.entryID) {
                let phase: DeliveryPhase
                let result: StageResult
                switch outcome {
                case .completed:
                    phase = waitForResult ? .awaitingInstallation : .handedOff
                    result = StageResult(.success, "iOS сообщила о завершении передачи. Если IPA сохранён в «Файлы», выберите его во внешнем инструменте.")
                case .cancelled:
                    phase = .packageVerified
                    result = StageResult(.cancelled, "Передача отменена. IPA можно отправить снова.")
                case .failed(let reason):
                    phase = .failed
                    result = StageResult(.failure, reason)
                }
                try await self.registry.moveDelivery(ticket.entryID, attempt: ticket.id, to: phase, detail: result.detail)
                return ((), result)
            }
        } catch {
            await release(ticket)
            throw error
        }
        await release(ticket)
    }

    private func release(_ ticket: HandoffTicket) async {
        await packages.releaseHandoffCopy(ticket.file)
        tickets.removeValue(forKey: ticket.entryID)
    }

    public func waitForInstallation(_ entryID: UUID, attempt: UUID) async throws {
        try await journal.check(.packageDelivery, source: .application, entryID: entryID) {
            let detail = "По отметке пользователя IPA открыт во внешнем инструменте. Результат установки ещё неизвестен."
            try await self.registry.moveDelivery(entryID, attempt: attempt, to: .awaitingInstallation, detail: detail)
            return ((), StageResult(.success, detail))
        }
    }
}

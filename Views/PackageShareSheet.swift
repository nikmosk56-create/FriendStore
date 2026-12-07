import FriendStoreRegistry
import FriendStoreUpdates
import SwiftUI
import UIKit

struct PackageShareSheet: UIViewControllerRepresentable {
    let ticket: HandoffTicket
    let finished: @MainActor @Sendable (ShareOutcome) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        Self.controller(file: ticket.file, finished: finished)
    }

    static func controller(file: URL, finished: @escaping @MainActor @Sendable (ShareOutcome) -> Void) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, error in
            let outcome: ShareOutcome
            if let error { outcome = .failed(error.localizedDescription) }
            else { outcome = completed ? .completed : .cancelled }
            Task { @MainActor in finished(outcome) }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct DeliveryStatus: View {
    let entry: RegistryEntry
    let wait: (UUID) -> Void

    var body: some View {
        if let operation = entry.delivery {
            Section("Передача версии \(operation.version)") {
                LabeledContent("Состояние", value: operation.phase.title)
                Text(operation.detail)
                LabeledContent("Обновлено", value: operation.changedAt.formatted())
                if operation.phase == .handedOff {
                    Button("IPA открыт во внешнем инструменте") { wait(operation.id) }
                }
                if operation.phase == .awaitingInstallation {
                    Text(entry.id == RegistryStore.ownID
                         ? "После обновления откройте FriendStore. Он сверит запущенную версию с ожидаемой."
                         : "Проверьте версию в самом приложении. Доступ к сведениям о его установке у FriendStore отсутствует.")
                }
                if let receipt = ExternalProvider().observedInstallation(for: entry) {
                    LabeledContent("Подтверждено запуском", value: "\(receipt.version) · \(receipt.confirmedAt.formatted())")
                }
            }
        }
        if let observation = entry.ownUpdate {
            Section("Последнее изменение FriendStore") {
                Text(observation.summary)
                Text(observation.expirationChange)
                LabeledContent("Обнаружено", value: observation.observedAt.formatted())
            }
        }
    }
}

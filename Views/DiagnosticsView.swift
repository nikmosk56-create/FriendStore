import FriendStoreModels
import SwiftUI

struct DiagnosticsView: View {
    @Environment(DashboardModel.self) private var model

    var body: some View {
        List {
            probe(.storage, symbol: "externaldrive", prompt: "Проверить хранилище",
                  explanation: "Запись, чтение и удаление файла в каталоге журнала.")
            probe(.https, symbol: "network", prompt: "Проверить HTTPS",
                  explanation: "Снимок сетевого пути и Wi-Fi, затем запрос HEAD к example.com.")
            probe(.combined, symbol: "checklist", prompt: "Запустить комплексный тест",
                  explanation: "Проверка защищённых данных, файла и сети за один запуск.")
            if let error = model.journalError { Text(error).foregroundStyle(.secondary) }
        }
        .navigationTitle("Диагностика")
    }

    private func probe(_ kind: OperationKind, symbol: String, prompt: String, explanation: String) -> some View {
        Section {
            Label(kind.title, systemImage: symbol).font(.headline)
            Text(explanation).font(.subheadline).foregroundStyle(.secondary)
            if let previous = model.records.first(where: { $0.kind == kind }) {
                NavigationLink { RecordDetail(record: previous) } label: {
                    LabeledContent("Результат") { OutcomeLabel(outcome: previous.outcome) }
                }
            }
            Button {
                Task { await model.run(kind) }
            } label: {
                HStack {
                    Text(prompt)
                    if model.activeKind == kind {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(model.activeKind != nil)
        }
    }
}

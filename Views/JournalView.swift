import FriendStoreKit
import SwiftUI
import UniformTypeIdentifiers

private struct JournalDocument: FileDocument {
    static let readableContentTypes = [UTType.json]
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct JournalView: View {
    @Environment(DashboardModel.self) private var model
    @State private var confirmingClear = false
    @State private var exporting = false
    @State private var document: JournalDocument?

    private var cannotClear: Bool {
        (model.records.isEmpty && model.journalError == nil) || model.records.contains { $0.outcome == .running }
    }

    var body: some View {
        List {
            if !model.records.isEmpty {
                Section {
                    ForEach(model.records) { record in
                        NavigationLink { RecordDetail(record: record) } label: { RecordRow(record: record) }
                    }
                } footer: {
                    Text("Журнал хранит до 200 последних запусков.")
                }
            }
        }
        .overlay {
            if let error = model.journalError {
                ContentUnavailableView("Журнал недоступен", systemImage: "exclamationmark.triangle",
                                       description: Text(error))
            } else if model.records.isEmpty {
                ContentUnavailableView("Журнал пуст", systemImage: "list.bullet.rectangle",
                                       description: Text("Здесь появятся результаты запусков из приложения и «Команд»."))
            }
        }
        .navigationTitle("Журнал")
        .refreshable { await model.refresh() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Экспорт JSON", systemImage: "square.and.arrow.up") {
                        Task {
                            do {
                                document = JournalDocument(data: try await OperationRunner.shared.export(workflowsOnly: true))
                                exporting = true
                            } catch { model.message = error.localizedDescription }
                        }
                    }
                    .disabled(model.records.isEmpty)
                    Button("Очистить журнал", systemImage: "trash", role: .destructive) { confirmingClear = true }
                        .disabled(cannotClear)
                } label: {
                    Label("Действия с журналом", systemImage: "ellipsis.circle")
                }
            }
        }
        .confirmationDialog("Удалить все записи?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Удалить записи", role: .destructive) { Task { await model.clear() } }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Сохраните нужные записи через «Экспорт JSON» перед удалением.") }
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "FriendStore-журнал") { result in
            if case .failure(let error) = result, (error as? CocoaError)?.code != .userCancelled {
                model.message = error.localizedDescription
            }
        }
    }
}

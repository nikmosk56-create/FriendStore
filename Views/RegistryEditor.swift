import FriendStoreRegistry
import SwiftUI

struct RegistryEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(DashboardModel.self) private var model
    let item: RegistryFormItem
    @State private var metadata: AppMetadata
    @State private var dated: Bool
    @State private var creation: Date
    @State private var expiration: Date
    @State private var errorText: String?
    @State private var saving = false

    init(item: RegistryFormItem) {
        self.item = item
        _metadata = State(initialValue: item.metadata)
        _dated = State(initialValue: item.metadata.expiration != nil)
        _creation = State(initialValue: item.metadata.creation ?? .now)
        _expiration = State(initialValue: item.metadata.expiration ?? Date.now.addingTimeInterval(7 * 86400))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Приложение") {
                    TextField("Название", text: $metadata.name)
                    TextField("Bundle ID", text: $metadata.bundleID)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .disabled(item.imported?.metadata.source == .ipa)
                    TextField("Версия (если известна)", text: $metadata.version)
                        .disabled(item.imported?.metadata.source == .ipa)
                }
                Section("Срок профиля") {
                    if let imported = item.imported {
                        Text(imported.metadata.source.title)
                        if let end = metadata.expiration, let start = metadata.creation {
                            LabeledContent("Создан", value: start.formatted())
                            LabeledContent("Действует до", value: end.formatted())
                        } else { Text("В файле отсутствует профиль") }
                        if let pattern = imported.bundlePattern { Text("Идентификатор профиля · \(pattern)") }
                        Text("При совпадении Bundle ID импорт обновит запись.")
                    } else {
                        Toggle("Известны даты", isOn: $dated)
                        if dated {
                            DatePicker("Создан", selection: $creation)
                            DatePicker("Действует до", selection: $expiration)
                        }
                        if item.metadata.source != .manual { Text("После ручной правки источником станет ручной ввод.") }
                    }
                }
                if let errorText { Text(errorText).foregroundStyle(.red) }
            }
            .navigationTitle(item.imported != nil ? "Импорт" : "Запись приложения")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") { Task { await save() } }.disabled(saving)
                }
            }
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            var input = metadata
            if let imported = item.imported {
                input = try imported.confirm(name: input.name, bundleID: input.bundleID, version: input.version)
            } else {
                input.source = .manual
                input.creation = dated ? creation : nil
                input.expiration = dated ? expiration : nil
            }
            try await RegistryStore.shared.put(input, editing: item.entryID)
            dismiss()
            await model.updateWarnings()
        } catch { errorText = error.localizedDescription }
    }
}

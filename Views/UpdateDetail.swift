import FriendStoreRegistry
import FriendStoreUpdates
import SwiftUI

struct UpdateDetail: View {
    @Environment(DashboardModel.self) private var model
    let id: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var mapping = ""
    @State private var removing = false

    var body: some View {
        List {
            if let entry = model.registry?.entries.first(where: { $0.id == id }) {
                Section(entry.metadata.name) {
                    Text(entry.metadata.bundleID).font(.footnote.monospaced())
                    LabeledContent(entry.metadata.source == .installed ? "Версия приложения" : "Версия в реестре",
                                   value: entry.metadata.version.isEmpty ? "Неизвестна" : entry.metadata.version)
                    if let expiration = entry.metadata.expiration {
                        LabeledContent(entry.id == RegistryStore.ownID ? "Собственный профиль до" : "Профиль из файла до", value: expiration.formatted())
                    }
                    TimelineView(.periodic(from: .now, by: 60)) { clock in
                        UpdateControls(entry: entry, now: clock.date)
                    }
                }
                Section("Источник обновлений") {
                    LabeledContent("Источник", value: entry.updates?.source.label ?? "Не выбран")
                    Button("Настроить источник") { model.sourceEntry = entry }
                    if let binding = entry.updates {
                        if let date = binding.checkedAt { LabeledContent("Проверено", value: date.formatted()) }
                        if let release = binding.release { LabeledContent("Версия источника", value: release.version) }
                        if let error = binding.lastError { Text(error).foregroundStyle(.red) }
                        Button("Проверить источник снова") { Task { await model.checkUpdate(id) } }
                            .disabled(model.busyUpdates.contains(id))
                    }
                }
                if let package = entry.availablePackage {
                    Section("Проверенный IPA") {
                        LabeledContent("Исходный Bundle ID", value: package.metadata.bundleID)
                        LabeledContent("Версия IPA", value: package.metadata.version)
                        Text(package.sha256).font(.caption.monospaced()).textSelection(.enabled)
                        if UpdateStep.next(for: entry, at: .now) != .share(package) {
                            Button("Установить через SideInstaller…") {
                                Task { await model.launchProvider(.install, id: id, package: package) }
                            }
                        }
                        Button("Экспортировать IPA…") { Task { await model.presentPackage(package, for: id) } }
                    }
                }
                Section("Профиль на устройстве") {
                    if entry.id != RegistryStore.ownID {
                        TextField("Bundle ID из SideInstaller", text: $mapping)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Связать установленный идентификатор") {
                            Task {
                                do { try await RegistryStore.shared.mapInstalledID(id, value: mapping) }
                                catch { model.message = error.localizedDescription }
                            }
                        }.disabled(mapping.isEmpty || mapping == entry.installedID)
                    }
                    if let target = entry.installedID {
                        LabeledContent("Фактический ID", value: target)
                        Button("Продлить через SideInstaller") { Task { await model.launchProvider(.refresh, id: id) } }
                    }
                    if let observation = entry.providerObservation {
                        LabeledContent("Срок по данным команды", value: observation.expiration.formatted())
                        LabeledContent("Получено", value: observation.received.formatted())
                    }
                    if let request = entry.providerRequest {
                        LabeledContent("Команда", value: request.action.shortcut)
                        Text(request.state.title)
                    }
                }.onAppear { mapping = entry.mappedID ?? "" }
                DeliveryStatus(entry: entry) { attempt in
                    Task {
                        do { try await PackageHandoff.shared.waitForInstallation(id, attempt: attempt) }
                        catch { model.message = error.localizedDescription }
                    }
                }
                Section("История операций") {
                    let rows = model.records.filter { $0.registryEntryID == id }
                    if rows.isEmpty { Text("История пуста").foregroundStyle(.secondary) }
                    ForEach(rows) { row in
                        NavigationLink { RecordDetail(record: row) } label: { RecordRow(record: row) }
                    }
                }
                if entry.id != RegistryStore.ownID {
                    Button("Убрать из реестра", role: .destructive) { removing = true }
                        .confirmationDialog("Удалить локальную запись об этом приложении?", isPresented: $removing, titleVisibility: .visible) {
                            Button("Убрать запись", role: .destructive) {
                                Task {
                                    do {
                                        try await RegistryStore.shared.remove(id)
                                        await model.updateWarnings()
                                        dismiss()
                                    } catch { model.message = error.localizedDescription }
                                }
                            }
                        }
                }
            } else { Text("Запись удалена") }
        }
        .navigationTitle("Обновление")
    }
}

struct SourceForm: View {
    let id: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var github: Bool
    @State private var address: String
    @State private var asset: String
    @State private var error: String?

    init(id: UUID, source: UpdateSource?) {
        self.id = id
        switch source {
        case let .github(repository, asset):
            _github = State(initialValue: true); _address = State(initialValue: repository); _asset = State(initialValue: asset ?? "")
        case let .manifest(url):
            _github = State(initialValue: false); _address = State(initialValue: url.absoluteString); _asset = State(initialValue: "")
        case nil:
            _github = State(initialValue: true); _address = State(initialValue: ""); _asset = State(initialValue: "")
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Тип источника", selection: $github) {
                    Text("GitHub Releases").tag(true)
                    Text("HTTPS-манифест").tag(false)
                }
                TextField(github ? "Владелец/репозиторий" : "https://…/release.json", text: $address)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                if github {
                    TextField("Имя IPA, если файлов несколько", text: $asset)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Text("Выберите открытый источник своего приложения или издателя, разрешившего распространение.")
                if let error { Text(error).foregroundStyle(.red) }
                Button("Отключить источник", role: .destructive) { Task { await save(nil) } }
            }
            .navigationTitle("Источник обновлений")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
                        if github { Task { await save(.github(repository: value, asset: asset.isEmpty ? nil : asset)) } }
                        else if let url = URL(string: value) { Task { await save(.manifest(url)) } }
                        else { error = UpdateError.source.localizedDescription }
                    }
                }
            }
        }
    }

    private func save(_ source: UpdateSource?) async {
        do { try await UpdateManager.shared.configure(id, source: source); dismiss() }
        catch { self.error = error.localizedDescription }
    }
}

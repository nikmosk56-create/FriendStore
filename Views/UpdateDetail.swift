import FriendStoreRegistry
import FriendStoreUpdates
import SwiftUI

struct UpdateDetail: View {
    @Environment(DashboardModel.self) private var model
    let id: UUID

    var body: some View {
        List {
            if let entry = model.registry?.entries.first(where: { $0.id == id }) {
                Section(entry.metadata.name) {
                    Text(entry.metadata.bundleID).font(.footnote.monospaced())
                    LabeledContent(entry.metadata.source == .installed ? "Версия приложения" : "Версия в реестре",
                                   value: entry.metadata.version.isEmpty ? "Неизвестна" : entry.metadata.version)
                    if let expiration = entry.metadata.expiration {
                        LabeledContent("Профиль записи до", value: expiration.formatted())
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
                if let package = entry.updates?.package {
                    Section("Проверенный пакет") {
                        LabeledContent("Версия IPA", value: package.metadata.version)
                        LabeledContent("Проверен", value: package.verifiedAt.formatted())
                        if let expiry = package.metadata.expiration { LabeledContent("Профиль IPA до", value: expiry.formatted()) }
                        else { Text("В IPA отсутствует профиль") }
                        Text(package.sha256).font(.caption.monospaced()).textSelection(.enabled)
                        if UpdateStep.next(for: entry, at: .now) != .share(package) {
                            Button("Передать сохранённый IPA версии \(package.metadata.version)…") {
                                Task { await model.presentPackage(package, for: id) }
                            }
                        }
                        Text("Для BariStore сохраните IPA в «Файлы», затем выберите его через Add IPA.")
                            .font(.footnote)
                    }
                }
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

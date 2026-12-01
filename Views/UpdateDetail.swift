import Combine
import FriendStoreModels
import FriendStorePackages
import FriendStoreRegistry
import FriendStoreUpdates
import SwiftUI

struct UpdateDetail: View {
    @Environment(DashboardModel.self) private var model
    let id: UUID
    @State private var editing = false
    @State private var checking = false
    @State private var downloading = false
    @State private var confirmation: AppRelease?
    @State private var shareURL: URL?
    @State private var notice: String?

    var body: some View {
        List {
            if let entry = model.registry?.entries.first(where: { $0.id == id }) {
                Section(entry.metadata.name) {
                    Text(entry.metadata.bundleID).font(.footnote.monospaced())
                    LabeledContent(entry.metadata.source == .installed ? "Версия приложения" : "Версия в реестре",
                                   value: entry.metadata.version.isEmpty ? "Неизвестна" : entry.metadata.version)
                    LabeledContent("Источник обновлений", value: entry.updates?.source.label ?? "Не выбран")
                    Button("Настроить источник") { editing = true }
                }
                if let binding = entry.updates {
                    Section("Обновление") {
                        if let date = binding.checkedAt { LabeledContent("Проверено", value: date.formatted()) }
                        if let error = binding.lastError { Text(error).foregroundStyle(.red) }
                        Button("Проверить обновления", systemImage: "arrow.clockwise") {
                            Task {
                                checking = true
                                defer { checking = false }
                                do { _ = try await UpdateManager.shared.check(id, source: .application) }
                                catch { notice = error.localizedDescription }
                            }
                        }.disabled(checking || downloading)
                        if let release = binding.release {
                            LabeledContent("Версия источника", value: release.version)
                            let newer = UpdateManager.newer(release, than: entry.metadata.version)
                            Text(newer == true ? "Доступно обновление" : newer == false ? "Более новой версии нет" : "Сравнение версий недоступно")
                            LabeledContent("Размер", value: ByteCountFormatter.string(fromByteCount: Int64(release.size), countStyle: .file))
                            if release.sha256 == nil { Text("Издатель не указал SHA-256.") }
                            if !downloading && newer != false {
                                Button("Загрузить обновление", systemImage: "arrow.down.circle") { confirmation = release }
                                    .disabled(release.sha256 == nil || checking)
                            }
                        }
                        if downloading {
                            ProgressView("Загружается и проверяется…")
                            Button("Отменить загрузку", role: .cancel) { Task { await UpdateManager.shared.cancel(id) } }
                        } else if let last = model.records.first(where: { $0.registryEntryID == id && $0.kind == .packageDownload }) {
                            LabeledContent("Последняя загрузка", value: last.outcome.title)
                        }
                    }
                    if let package = binding.package {
                        Section("Проверенный пакет") {
                            LabeledContent("Версия IPA", value: package.metadata.version)
                            LabeledContent("Проверен", value: package.verifiedAt.formatted())
                            if let expiry = package.metadata.expiration { LabeledContent("Профиль до", value: expiry.formatted()) }
                            else { Text("В IPA отсутствует профиль") }
                            Text(package.sha256).font(.caption.monospaced()).textSelection(.enabled)
                            Button("Подготовить IPA к передаче") {
                                Task {
                                    do { shareURL = try await PackageManager.shared.export(package) }
                                    catch { shareURL = nil; notice = error.localizedDescription }
                                }
                            }
                            if let shareURL { ShareLink(item: shareURL) { Label("Передать IPA", systemImage: "square.and.arrow.up") } }
                            Button("Подпись пакета") {
                                Task {
                                    do {
                                        let file = try await PackageManager.shared.export(package)
                                        if case let .requiresExternalAction(reason) = try await ExternalProvider().sign(package, file: file) {
                                            notice = "Требуется внешнее действие. " + reason
                                        }
                                    } catch { notice = error.localizedDescription }
                                }
                            }
                            Button("Установка пакета") {
                                Task {
                                    do {
                                        let file = try await PackageManager.shared.export(package)
                                        if case let .requiresExternalAction(reason) = try await ExternalProvider().install(package, file: file) {
                                            notice = "Требуется внешнее действие. " + reason
                                        }
                                    } catch { notice = error.localizedDescription }
                                }
                            }
                        }
                    }
                }
                Section("История операций") {
                    let rows = model.records.filter { $0.registryEntryID == id }
                    if rows.isEmpty { Text("Проверок и загрузок ещё не было").foregroundStyle(.secondary) }
                    ForEach(rows) { row in
                        NavigationLink { RecordDetail(record: row) } label: { RecordRow(record: row) }
                    }
                }
            } else { Text("Запись удалена") }
        }
        .navigationTitle("Обновления")
        .task { downloading = await UpdateManager.shared.isDownloading(id) }
        .onReceive(NotificationCenter.default.publisher(for: UpdateManager.changed).receive(on: RunLoop.main)) { _ in
            Task { downloading = await UpdateManager.shared.isDownloading(id) }
        }
        .onChange(of: model.registry?.entries.first(where: { $0.id == id })?.updates?.package?.sha256) { shareURL = nil }
        .sheet(isPresented: $editing) {
            SourceForm(id: id, source: model.registry?.entries.first(where: { $0.id == id })?.updates?.source)
        }
        .confirmationDialog("Загрузить IPA?", isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
                            presenting: confirmation) { release in
            Button("Загрузить") {
                Task {
                    do { _ = try await UpdateManager.shared.download(id, confirmed: release) }
                    catch is CancellationError { notice = "Загрузка отменена." }
                    catch { notice = error.localizedDescription }
                }
            }
        } message: { release in
            Text("Версия \(release.version) · \(release.url.host ?? "") · \(release.size) байт")
        }
        .alert("Обновления", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("Закрыть", role: .cancel) {}
        } message: { Text(notice ?? "") }
    }
}

private struct SourceForm: View {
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

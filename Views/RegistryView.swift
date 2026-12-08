import FriendStoreRegistry
import FriendStoreUpdates
import SwiftUI
import UniformTypeIdentifiers

struct RegistryFormItem: Identifiable {
    let id = UUID()
    var entryID: UUID?
    var metadata: AppMetadata
    var imported: ImportedMetadata?
}

struct RegistryView: View {
    @Environment(DashboardModel.self) private var model
    @State private var form: RegistryFormItem?
    @State private var checkingUpdates = false
    @State private var importing = false
    @State private var busy = false
    @State private var ascending = true
    @State private var needsRenewalOnly = false
    @State private var deleting: RegistryEntry?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { clock in registryList(at: clock.date) }
    }

    private func registryList(at now: Date) -> some View {
        List {
            if let state = model.registry {
                Group {
                    LabeledContent("Зарегистрировано", value: "\(state.entries.count)")
                    LabeledContent("Истекают за 48 ч", value: "\(state.entries.filter { $0.status(at: now) == .expiring }.count)")
                }
                Button("Проверить все профили", systemImage: "arrow.clockwise") {
                    Task {
                        busy = true
                        defer { busy = false }
                        do { model.message = try await RegistryChecks.shared.all(source: .application) }
                        catch { model.message = error.localizedDescription }
                    }
                }
                .disabled(busy)
                Button("Проверить обновления", systemImage: "arrow.down.circle") {
                    Task {
                        checkingUpdates = true
                        defer { checkingUpdates = false }
                        do { model.message = try await UpdateManager.shared.checkAll(source: .application) }
                        catch { model.message = error.localizedDescription }
                    }
                }.disabled(checkingUpdates)
                Picker("Показать приложения", selection: $needsRenewalOnly) {
                    Text("Все").tag(false)
                    Text("Срок профиля").tag(true)
                }.pickerStyle(.segmented)
                let sorted = ascending ? state.sortedEntries : Array(state.sortedEntries.reversed())
                let rows = needsRenewalOnly ? sorted.filter { $0.needsProfileUpdate(at: now) } : sorted
                if needsRenewalOnly {
                    Text(rows.isEmpty ? "Нет известных профилей, истёкших или истекающих за 48 часов." :
                         "Профили с истёкшим сроком или остатком до 48 часов.")
                        .font(.footnote)
                }
                ForEach(rows) { entry in
                    VStack(alignment: .leading, spacing: 8) {
                        NavigationLink { UpdateDetail(id: entry.id) } label: { RegistryCard(entry: entry, now: now) }
                        UpdateControls(entry: entry, now: now)
                    }
                        .swipeActions {
                            if entry.id != RegistryStore.ownID {
                                Button("Удалить", role: .destructive) { deleting = entry }
                                Button("Изменить") { form = RegistryFormItem(entryID: entry.id, metadata: entry.metadata) }
                            }
                        }
                        .contextMenu {
                            if entry.id != RegistryStore.ownID {
                                Button("Изменить") { form = RegistryFormItem(entryID: entry.id, metadata: entry.metadata) }
                                Button("Удалить", role: .destructive) { deleting = entry }
                            }
                        }
                }
            } else { ProgressView("Загрузка реестра…") }
        }
        .navigationTitle("Приложения")
        .task { await model.refreshRegistry() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(ascending ? "Сначала поздние сроки" : "Сначала ближайшие сроки",
                           systemImage: "arrow.up.arrow.down") { ascending.toggle() }
                    Button("Добавить вручную", systemImage: "plus") { form = RegistryFormItem(metadata: AppMetadata()) }
                    Button("Импорт профиля или IPA", systemImage: "doc.badge.plus") { importing = true }
                } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("Действия с реестром") }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .item]) { result in
            Task {
                do {
                    let url = try result.get()
                    let imported = try await Task.detached(priority: .userInitiated) { try MetadataImport.read(url) }.value
                    form = RegistryFormItem(metadata: imported.metadata, imported: imported)
                } catch {
                    if (error as? CocoaError)?.code != .userCancelled { model.message = error.localizedDescription }
                }
            }
        }
        .sheet(item: $form) { RegistryEditor(item: $0) }
        .confirmationDialog("Удалить запись из реестра?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { entry in
            Button("Удалить", role: .destructive) {
                Task {
                    do { try await RegistryStore.shared.remove(entry.id); await model.updateWarnings() }
                    catch { model.message = error.localizedDescription }
                }
            }
        }
    }
}

private struct RegistryCard: View {
    let entry: RegistryEntry
    let now: Date

    private func remainingLabel(_ seconds: TimeInterval) -> String {
        guard seconds < 315_576_000_000 else { return "более 10 000 лет" }
        let minutes = Int(ceil(seconds / 60))
        return "\(minutes / 1440) дн. \((minutes / 60) % 24) ч. \(minutes % 60) мин."
    }

    var body: some View {
        let status = entry.status(at: now)
        VStack(alignment: .leading, spacing: 5) {
            Text(entry.metadata.name).font(.headline)
            Text(entry.metadata.bundleID).font(.caption.monospaced()).textSelection(.enabled)
            Label(status.rawValue, systemImage: status == .valid ? "checkmark.circle" : "clock")
                .foregroundStyle(status == .expired ? Color.red : status == .expiring ? Color.orange : Color.primary)
            if let remaining = entry.remaining(at: now), let expiration = entry.metadata.expiration {
                Text("До \(expiration.formatted(date: .numeric, time: .shortened)) · \(remainingLabel(remaining))")
            }
            Text(entry.metadata.source.title + (entry.metadata.version.isEmpty ? "" : " · " + entry.metadata.version))
            if let release = entry.updates?.release, UpdateManager.newer(release, than: entry.metadata.version) == true {
                Label("Доступно обновление \(release.version)", systemImage: "arrow.down.circle").foregroundStyle(.tint)
            }
            if entry.metadata.source != .installed { Text("Установка на устройстве не подтверждена") }
            if let date = entry.checkedAt { Text("Проверено \(date.formatted(date: .numeric, time: .shortened))") }
        }
        .font(.footnote)
        .padding(.vertical, 4)
    }
}

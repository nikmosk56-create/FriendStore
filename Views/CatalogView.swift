import FriendStoreRegistry
import FriendStoreUpdates
import SwiftUI
import UniformTypeIdentifiers

struct CatalogView: View {
    @Environment(DashboardModel.self) private var model
    @State private var query = ""
    @State private var importing = false
    @State private var adding = false
    @State private var reading = false

    var body: some View {
        List {
            Section {
                Button("Открыть IPA из Файлов", systemImage: "doc.badge.plus") { importing = true }
                    .disabled(reading)
                Button("Получить из источника", systemImage: "arrow.down.circle") { adding = true }
                if reading { ProgressView("Проверка IPA…") }
            }
            ForEach((model.registry?.entries ?? []).filter { entry in
                entry.managed && (query.isEmpty || entry.metadata.name.localizedCaseInsensitiveContains(query)
                    || entry.packageID.localizedCaseInsensitiveContains(query))
            }) { entry in
                NavigationLink { UpdateDetail(id: entry.id) } label: {
                    VStack(alignment: .leading) {
                        Text(entry.metadata.name).font(.headline)
                        Text(entry.packageID).font(.caption.monospaced()).foregroundStyle(.secondary)
                        if let p = entry.availablePackage { Text("IPA \(p.metadata.version) подготовлен").font(.footnote) }
                    }
                }
            }
        }
        .navigationTitle("Каталог")
        .searchable(text: $query, prompt: "Название или Bundle ID")
        .sheet(isPresented: $adding) { CatalogSourceView() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
            Task {
                reading = true
                defer { reading = false }
                do {
                    let url = try result.get()
                    _ = try await UpdateManager.shared.importFile(url)
                    await model.refreshRegistry()
                } catch let error as CocoaError where error.code == .userCancelled {}
                catch { model.message = error.localizedDescription }
            }
        }
    }
}

private struct CatalogSourceView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var github = true
    @State private var address = "nikmosk56-create/FriendStore"
    @State private var bundleID = "org.friendstore.core"
    @State private var release: AppRelease?
    @State private var error: String?
    @State private var busy = false

    private var source: UpdateSource? {
        if github { return .github(repository: address, asset: nil) }
        return URL(string: address).map(UpdateSource.manifest)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Источник своего или разрешённого приложения") {
                    Picker("Формат", selection: $github) {
                        Text("GitHub Releases").tag(true)
                        Text("HTTPS-манифест").tag(false)
                    }
                    TextField(github ? "Владелец/репозиторий" : "https://…", text: $address)
                    TextField("Исходный Bundle ID", text: $bundleID)
                }.autocorrectionDisabled().textInputAutocapitalization(.never).disabled(busy)
                if let release {
                    LabeledContent("Версия", value: release.version)
                    LabeledContent("Размер", value: ByteCountFormatter.string(fromByteCount: Int64(release.size), countStyle: .file))
                    Text(release.url.host ?? "").font(.footnote)
                    Button("Получить и проверить IPA") { Task { await fetch(confirmed: release) } }
                        .disabled(busy || release.sha256 == nil)
                    if release.sha256 == nil { Text("Издатель не указал SHA-256.") }
                } else {
                    Button("Найти IPA") { Task { await fetch(confirmed: nil) } }.disabled(busy || bundleID.isEmpty)
                }
                if busy { ProgressView() }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .onChange(of: address) { release = nil }
            .onChange(of: bundleID) { release = nil }
            .onChange(of: github) { release = nil; address = "" }
            .navigationTitle("Получение IPA")
            .toolbar { Button("Закрыть") { dismiss() } }
        }
    }

    private func fetch(confirmed: AppRelease?) async {
        guard !busy, let source else { return }
        busy = true
        defer { busy = false }
        error = nil
        do {
            if let confirmed {
                _ = try await UpdateManager.shared.acquire(confirmed, from: source, bundleID: bundleID)
                dismiss()
            } else { release = try await UpdateManager.shared.preview(source, bundleID: bundleID) }
        } catch { self.error = error.localizedDescription }
    }
}

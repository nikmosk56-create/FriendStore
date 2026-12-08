import FriendStorePackages
import FriendStoreRegistry
import FriendStoreUpdates
import SwiftUI
import UIKit

extension DashboardModel {
    func checkUpdate(_ id: UUID) async {
        guard busyUpdates.insert(id).inserted else { return }
        defer { busyUpdates.remove(id) }
        do { _ = try await UpdateManager.shared.check(id, source: .application) }
        catch { message = error.localizedDescription }
        await refreshRegistry()
    }

    func receive(_ release: AppRelease, for id: UUID, thenShare: Bool) async {
        guard busyUpdates.insert(id).inserted else { return }
        downloadingUpdates.insert(id)
        defer { busyUpdates.remove(id); downloadingUpdates.remove(id) }
        do {
            let package = try await UpdateManager.shared.download(id, confirmed: release)
            if thenShare { await presentPackage(package, for: id) }
        } catch is CancellationError { message = "Загрузка отменена." }
        catch { message = error.localizedDescription }
        await refreshRegistry()
    }

    func presentPackage(_ package: PackageReceipt, for id: UUID) async {
        guard UIApplication.shared.applicationState == .active, shareTicket == nil, !openingShare else { return }
        openingShare = true
        defer { openingShare = false }
        do {
            let ticket = try await PackageHandoff.shared.begin(id, package: package)
            if UIApplication.shared.applicationState == .active { shareTicket = ticket }
            else { try await PackageHandoff.shared.finish(ticket, outcome: .cancelled) }
        } catch { message = error.localizedDescription }
    }

    func finishSharing(_ ticket: HandoffTicket, result: ShareOutcome) async {
        if shareTicket?.id == ticket.id { shareTicket = nil }
        do { try await PackageHandoff.shared.finish(ticket, outcome: result, waitForResult: true) }
        catch { message = error.localizedDescription }
        await refreshRegistry()
    }
}

struct UpdateControls: View {
    @Environment(DashboardModel.self) private var model
    let entry: RegistryEntry
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.downloadingUpdates.contains(entry.id) {
                ProgressView("Получаем и проверяем IPA…")
                Button("Отменить загрузку") { Task { await UpdateManager.shared.cancel(entry.id) } }
            } else if model.busyUpdates.contains(entry.id) {
                ProgressView("Проверяем источник…")
            } else {
                if let error = entry.updates?.lastError { Text(error).foregroundStyle(.red) }
                actions
            }
        }
        .buttonStyle(.borderless)
    }

    @ViewBuilder private var actions: some View {
        switch UpdateStep.next(for: entry, at: now) {
        case .configure:
            Button("Выбрать источник обновлений") { model.sourceEntry = entry }
        case .check:
            if let release = entry.updates?.release { Text("Последняя проверка: версия \(release.version).") }
            Button("Проверить обновление") { Task { await model.checkUpdate(entry.id) } }
        case .missingDigest:
            Text("У релиза отсутствует подходящая контрольная сумма SHA-256.")
            Button("Проверить источник снова") { Task { await model.checkUpdate(entry.id) } }
        case .download(let release):
            Text("IPA \(release.version) · \(release.url.host ?? "") · \(ByteCountFormatter.string(fromByteCount: Int64(release.size), countStyle: .file))")
                .font(.footnote)
            Button("Загрузить и выбрать получателя…") { Task { await model.receive(release, for: entry.id, thenShare: true) } }
            Button("Только подготовить IPA") { Task { await model.receive(release, for: entry.id, thenShare: false) } }
        case .share(let package):
            Button("Выбрать получателя IPA \(package.metadata.version)…", systemImage: "square.and.arrow.up") {
                Task { await model.presentPackage(package, for: entry.id) }
            }.disabled(model.openingShare)
            if entry.delivery?.phase == .failed, let release = entry.updates?.release {
                Button("Заново загрузить проверенный пакет") { Task { await model.receive(release, for: entry.id, thenShare: false) } }
            }
        case .waiting:
            Text("Ожидается установка \(entry.delivery?.version ?? "").")
            Text(entry.id == RegistryStore.ownID ? "Завершите обновление у получателя и откройте FriendStore."
                 : "Завершите обновление у получателя и проверьте версию в приложении.")
                .font(.footnote)
        case .confirmed:
            Label("Запущена ожидаемая версия \(entry.metadata.version)", systemImage: "checkmark.circle")
            if entry.updates == nil {
                Button("Выбрать источник обновлений") { model.sourceEntry = entry }
            } else {
                Button("Проверить обновление") { Task { await model.checkUpdate(entry.id) } }
            }
        }
    }
}

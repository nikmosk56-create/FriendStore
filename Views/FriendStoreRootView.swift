import Combine
import FriendStoreKit
import FriendStoreModels
import FriendStorePackages
import FriendStoreProfiles
import FriendStoreRegistry
import FriendStoreUpdates
import Observation
import SwiftUI

@MainActor
@Observable
final class DashboardModel {
    private(set) var records: [RunRecord] = []
    private(set) var journalError: String?
    var message: String?
    var shareTicket: HandoffTicket?
    var sourceEntry: RegistryEntry?
    var openingShare = false
    var busyUpdates = Set<UUID>()
    var downloadingUpdates = Set<UUID>()
    private var revision = 0

    private(set) var profile: ProfileCheck?

    func refreshProfile() async {
        do { profile = try await RegistryChecks.shared.own(source: .application) }
        catch { message = error.localizedDescription }
        await refreshRegistry()
    }

    private(set) var registry: RegistrySnapshot?
    private var registryRevision = 0

    func refreshRegistry() async {
        registryRevision += 1
        let requested = registryRevision
        do {
            let snapshot = try await RegistryStore.shared.snapshot()
            if requested == registryRevision { registry = snapshot }
        } catch { message = error.localizedDescription }
    }

    func updateWarnings() async {
        do { _ = try await RegistryChecks.updateWarnings() }
        catch { message = error.localizedDescription }
        await refreshRegistry()
    }

    func refresh() async {
        revision += 1
        let requested = revision
        do {
            let snapshot = try await OperationRunner.shared.records()
            guard requested == revision else { return }
            records = snapshot.filter { $0.kind.isWorkflow }
            journalError = nil
        } catch {
            guard requested == revision else { return }
            journalError = error.localizedDescription
            records = []
        }
    }

    func clear() async {
        do { try await OperationRunner.shared.clear() } catch { message = error.localizedDescription }
        await refresh()
    }
}

public struct FriendStoreRootView: View {
    @State private var model = DashboardModel()
    @Environment(\.scenePhase) private var phase

    public init() {}

    public var body: some View {
        TabView {
            Tab("Каталог", systemImage: "square.grid.2x2") { NavigationStack { CatalogView() } }
            Tab("Мои приложения", systemImage: "square.stack.3d.up") { NavigationStack { RegistryView() } }
            Tab("Настройки", systemImage: "gearshape") { NavigationStack { SettingsView() } }
        }
        .sheet(item: $model.shareTicket) { ticket in
            PackageShareSheet(ticket: ticket) { result in
                Task { await model.finishSharing(ticket, result: result) }
            }.interactiveDismissDisabled()
        }
        .sheet(item: $model.sourceEntry) { entry in
            SourceForm(id: entry.id, source: entry.updates?.source)
        }
        .environment(model)
        .environment(\.locale, Locale(identifier: "ru"))
        .task(id: phase) {
            if phase == .active {
                await model.refresh()
                await model.refreshProfile()
                do { try await PackageManager.shared.maintain() } catch { model.message = error.localizedDescription }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: OperationRunner.journalChanged).receive(on: RunLoop.main)) { _ in
            Task { await model.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: RegistryStore.changed).receive(on: RunLoop.main)) { _ in
            Task { await model.refreshRegistry() }
        }
        .alert("FriendStore", isPresented: Binding(
            get: { model.message != nil },
            set: { if !$0 { model.message = nil } }
        )) {
            Button("Закрыть", role: .cancel) {}
        } message: {
            Text(model.message ?? "")
        }
    }
}

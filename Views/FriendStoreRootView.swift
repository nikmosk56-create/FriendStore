import Combine
import FriendStoreKit
import FriendStoreModels
import FriendStoreProfiles
import Observation
import SwiftUI

@MainActor
@Observable
final class DashboardModel {
    private(set) var records: [RunRecord] = []
    private(set) var activeKind: OperationKind?
    private(set) var journalError: String?
    var message: String?
    private var revision = 0

    private(set) var profile: ProfileCheck?

    func refreshProfile() async {
        profile = await ProfileMonitor.shared.check()
    }

    func refresh() async {
        revision += 1
        let requested = revision
        do {
            let snapshot = try await OperationRunner.shared.records()
            guard requested == revision else { return }
            records = snapshot
            journalError = nil
        } catch {
            guard requested == revision else { return }
            journalError = error.localizedDescription
            records = []
        }
    }

    func run(_ kind: OperationKind) async {
        guard activeKind == nil else { return }
        activeKind = kind
        defer { activeKind = nil }
        do {
            let report = try await AppOperations.run(kind, source: .application)
            if report.record.outcome != .success || report.notificationWarning != nil {
                message = report.summary
            }
        } catch {
            message = error.localizedDescription
        }
        await refresh()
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
            Tab("Главная", systemImage: "waveform.path.ecg") { NavigationStack { HomeView() } }
            Tab("Диагностика", systemImage: "stethoscope") { NavigationStack { DiagnosticsView() } }
            Tab("Журнал", systemImage: "list.bullet.rectangle") { NavigationStack { JournalView() } }
            Tab("Настройки", systemImage: "gearshape") { NavigationStack { SettingsView() } }
        }
        .environment(model)
        .environment(\.locale, Locale(identifier: "ru"))
        .task(id: phase) {
            if phase == .active {
                await model.refresh()
                await model.refreshProfile()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: OperationRunner.journalChanged).receive(on: RunLoop.main)) { _ in
            Task { await model.refresh() }
        }
        .alert("FriendStore Core", isPresented: Binding(
            get: { model.message != nil },
            set: { if !$0 { model.message = nil } }
        )) {
            Button("Закрыть", role: .cancel) {}
        } message: {
            Text(model.message ?? "")
        }
    }
}

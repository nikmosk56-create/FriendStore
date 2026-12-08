import FriendStoreRegistry
import FriendStoreUpdates
import SwiftUI

struct RegistryView: View {
    @Environment(DashboardModel.self) private var model
    @State private var refreshAll = false

    var body: some View {
        List {
            if let state = model.registry {
                ForEach(state.sortedEntries.filter { $0.managed && ($0.id == RegistryStore.ownID ||
                    $0.providerObservation != nil || $0.providerRequest != nil || $0.delivery != nil) }) { entry in
                    NavigationLink { UpdateDetail(id: entry.id) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.metadata.name).font(.headline)
                            if entry.id == RegistryStore.ownID { Text("На устройстве · \(entry.metadata.version)") }
                            else if let observation = entry.providerObservation {
                                Text("По данным команды · \(observation.version ?? "версия неизвестна")")
                            } else { Text("Ожидается результат установки") }
                            if let release = entry.updates?.release,
                               UpdateManager.newer(release, than: entry.referenceVersion) == true {
                                Text("Доступно обновление до \(release.version)")
                            }
                            if let expiry = entry.observedExpiry {
                                Text("Профиль до \(expiry.formatted())").foregroundStyle(expiry <= .now ? Color.red : .secondary)
                            }
                        }.font(.subheadline)
                    }
                }
                Button("Продлить все через SideInstaller", systemImage: "arrow.triangle.2.circlepath") { refreshAll = true }
            } else { ProgressView() }
        }
        .navigationTitle("Мои приложения")
        .confirmationDialog("Запустить Refresh All Apps для всех доступных провайдеру приложений?",
                            isPresented: $refreshAll, titleVisibility: .visible) {
            Button("Открыть команду продления") { Task { await model.launchProvider(.refreshAll, id: nil) } }
        }
    }
}

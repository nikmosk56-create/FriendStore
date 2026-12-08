import FriendStoreKit
import FriendStoreProfiles
import FriendStoreRegistry
import SwiftUI
import UIKit
import UserNotifications

struct SettingsView: View {
    @Environment(DashboardModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var authorization: UNAuthorizationStatus?
    @State private var requesting = false
    @State private var providerAvailable = false
    @State private var vpnAvailable = false
    @AppStorage("SideInstaller.shortcutsConfigured") private var configured = false

    var body: some View {
        Form {
            Section("Провайдер · SideInstaller") {
                LabeledContent("Обработчик SideInstaller", value: providerAvailable ? "Доступен" : "Не обнаружен")
                LabeledContent("Обработчик LocalDevVPN", value: vpnAvailable ? "Доступен" : "Не обнаружен")
                NavigationLink("Настроить команды SideInstaller") {
                    List {
                        Text("Используйте официальную копию SideInstaller 2.4.2. Настройте свою учётную запись и необходимые разрешения в провайдере.")
                        Text("В «Командах» создайте FriendStore Install, FriendStore Refresh и FriendStore Refresh All по инструкции. Имена должны совпадать.")
                        Text("Install: вход команды → «Получить проверенный IPA FriendStore» → Install IPA от SideInstaller.")
                        Text("Refresh: вход → «Получить Bundle ID для продления» → выбрать совпадающую запись Get Sideloaded Apps → Refresh App. Для всех записей используйте Refresh All Apps.")
                        Text("После операции повторите Get Sideloaded Apps и передайте Bundle ID, версию и Expiration Date в «Записать сведения профиля от провайдера» с первоначальным номером запроса.")
                        Link("Инструкция по действиям и автоматизации", destination: URL(string: "https://github.com/nikmosk56-create/FriendStore/blob/9a8f76de7d8cc45f15452956b2548708cf010e17/docs/MVP-PROVIDER.md")!)
                        Link("Открыть «Команды»", destination: URL(string: "shortcuts://")!)
                        Toggle("Я настроил команды", isOn: $configured)
                    }.navigationTitle("Настройка")
                }
                LabeledContent("Настройка владельцем", value: configured ? "Отмечена" : "Требуется")
                Text("Запрос входа или подтверждения появится в SideInstaller. Автоматизация продления может потребовать разблокировки.")
                    .font(.footnote)
            }
            Section {
                LabeledContent("Разрешение", value: statusText)
                if authorization == .notDetermined {
                    Button("Разрешить уведомления") {
                        Task {
                            requesting = true
                            defer { requesting = false }
                            do { try await ResultNotifications.requestPermission() } catch { model.message = error.localizedDescription }
                            authorization = await ResultNotifications.authorization()
                            await model.refreshProfile()
                        }
                    }
                    .disabled(requesting)
                } else if authorization != nil {
                    Button("Открыть настройки уведомлений") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    }
                }
            } header: {
                Text("Уведомления")
            } footer: {
                Text("iOS может показать результат проверки обновлений. Запись в журнале сохраняется при любом разрешении.")
            }
            Section("Предупреждения о сроках") {
                ForEach([48, 24, 6], id: \.self) { hours in
                    Toggle("За \(hours) ч", isOn: Binding(
                        get: { model.registry?.thresholds.contains(hours) == true },
                        set: { enabled in
                            Task {
                                do {
                                    try await RegistryStore.shared.setThreshold(hours, enabled: enabled)
                                    await model.updateWarnings()
                                } catch { model.message = error.localizedDescription }
                            }
                        }
                    ))
                }
            }
            Section("Профиль этого приложения") {
                if let profile = model.profile {
                    switch profile.result {
                    case .success(let metadata):
                        LabeledContent("Создан", value: metadata.creation.formatted(date: .numeric, time: .shortened))
                        LabeledContent("Действует до", value: metadata.expiration.formatted(date: .numeric, time: .shortened))
                        TimelineView(.periodic(from: .now, by: 60)) { context in
                            Text(metadata.status(at: context.date))
                        }
                        if let reminder = profile.reminder { Text(reminder).font(.footnote) }
                    case .failure(let error):
                        Text(error.localizedDescription)
                    }
                } else {
                    Text("Профиль проверяется…")
                }
                Button("Проверить профиль") { Task { await model.refreshProfile() } }
            }
            Section { NavigationLink("Журнал операций и ошибок") { JournalView() } }
            Section("Приложение") {
                LabeledContent("Название", value: "FriendStore")
                LabeledContent("Версия", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                LabeledContent("Оформление", value: "Системное")
            }
        }
        .navigationTitle("Настройки")
        .task(id: phase) { if phase == .active {
            providerAvailable = UIApplication.shared.canOpenURL(URL(string: "sideinstaller://")!)
            vpnAvailable = UIApplication.shared.canOpenURL(URL(string: "localdevvpn://")!)
            authorization = await ResultNotifications.authorization()
        } }
    }

    private var statusText: String {
        guard let authorization else { return "Проверяется…" }
        switch authorization {
        case .notDetermined: return "Ещё не запрошено"
        case .denied: return "Запрещено"
        case .authorized: return "Разрешено"
        case .provisional: return "Тихая доставка"
        case .ephemeral: return "Временное"
        @unknown default: return "Неизвестно"
        }
    }
}

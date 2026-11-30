import FriendStoreKit
import SwiftUI
import UIKit
import UserNotifications

struct SettingsView: View {
    @Environment(DashboardModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var authorization: UNAuthorizationStatus?
    @State private var requesting = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Разрешение", value: statusText)
                if authorization == .notDetermined {
                    Button("Разрешить уведомления") {
                        Task {
                            requesting = true
                            defer { requesting = false }
                            do { try await ResultNotifications.requestPermission() } catch { model.message = error.localizedDescription }
                            authorization = await ResultNotifications.authorization()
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
                Text("iOS может показать результат после завершения теста. Запись в журнале сохраняется при любом разрешении.")
            }
            Section("Приложение") {
                LabeledContent("Название", value: "FriendStore Core")
                LabeledContent("Версия", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                LabeledContent("Оформление", value: "Системное")
            }
        }
        .navigationTitle("Настройки")
        .task(id: phase) { if phase == .active { authorization = await ResultNotifications.authorization() } }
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

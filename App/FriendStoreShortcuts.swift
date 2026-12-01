import AppIntents
import FriendStoreIntents

struct IncludedIntentPackages: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] { [FriendStoreIntentsPackage.self] }
}

struct FriendStoreShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RunCoreTestIntent(),
            phrases: ["Выполни тест в \(.applicationName)"],
            shortTitle: "Выполнить тест",
            systemImageName: "waveform.path.ecg"
        )
        AppShortcut(
            intent: TestHTTPSIntent(), phrases: ["Проверь HTTPS в \(.applicationName)"],
            shortTitle: "Проверить HTTPS", systemImageName: "network"
        )
        AppShortcut(
            intent: TestStorageIntent(), phrases: ["Проверь хранилище в \(.applicationName)"],
            shortTitle: "Проверить хранилище", systemImageName: "externaldrive"
        )
        AppShortcut(
            intent: CheckUpdatesIntent(), phrases: ["Проверь обновления в \(.applicationName)"],
            shortTitle: "Проверить обновления", systemImageName: "arrow.down.circle"
        )
        AppShortcut(
            intent: CheckAllProfilesIntent(), phrases: ["Проверь все профили в \(.applicationName)"],
            shortTitle: "Проверить все профили", systemImageName: "square.stack.3d.up"
        )
        AppShortcut(
            intent: CheckProfileExpiryIntent(), phrases: ["Проверь срок профиля в \(.applicationName)"],
            shortTitle: "Проверить профиль", systemImageName: "calendar.badge.clock"
        )
        AppShortcut(
            intent: RunBackgroundSuiteIntent(), phrases: ["Выполни комплексный тест в \(.applicationName)"],
            shortTitle: "Комплексный тест", systemImageName: "checklist"
        )
    }
}

import AppIntents
import FriendStoreIntents

struct IncludedIntentPackages: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] { [FriendStoreIntentsPackage.self] }
}

struct FriendStoreShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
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
    }
}

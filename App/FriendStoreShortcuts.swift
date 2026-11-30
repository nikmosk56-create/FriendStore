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
    }
}

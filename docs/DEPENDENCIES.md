# Версии, зависимости и лицензии

**Исторический документ.** Для FriendStore 0.1.0 см. [решение по архитектуре](MVP-DESIGN.md), [лицензии и зависимости](MVP-LICENSES.md) и [условия проверки провайдера](MVP-TESTS.md).


Версия в таблице относится к приложению. Ревизия указывает дерево исходников, по которому сделаны выводы. При подключении чужой библиотеки условия её конкретной версии нужно проверять отдельно от лицензии основного проекта.

| Проект и ревизия | Языки и назначение | Зависимости и документы | Условия |
| --- | --- | --- | --- |
| BariStore **1.2.3**, `25f161c10df1f84af4bd06cad6ae1ff9b06fbf4f` | Rust 2021, HTML/CSS/JavaScript интерфейса, JavaScript инструментов. Rust-модуль рассчитан на хост rootshell. | `Cargo.toml`, `Cargo.lock`, `.cargo/config.toml`, `ui/index.html`. Tokio с ограниченными features, serde/serde_json, plist, zip, flate2, image, RustCrypto и др. `idevice-srp` и `smoltcp` объявлены в dev-dependencies. | MIT для собственного кода. В `THIRD_PARTY_NOTICES.md` авторы перечисляют 111 обычных crates для WASI и их условия, включая MIT/Apache, BSD, Zlib и Unicode. |
| rootshell **1.0.18 (185)** в публичной ревизии `271a36cd3696ad1dbe9513a54257beee88633d50` | Swift, WebKit и JavaScript worker, нативные компоненты терминала и интеграции. | `rootshell.xcodeproj/project.pbxproj`, `Resources/Wasm/wasm-worker.js`, `rootshell/Features/Wasm/WasmRuntime.swift`. В `rootshell.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` 49 закреплённых пакетов, например swift-crypto 3.15.1, Soto 7.15.0, citadel-rootshell 0.12.14 и libarchive_ios-rootshell 0.1.2. | `LICENSE` — MIT для кода проекта. Внешние библиотеки и встроенные инструменты имеют самостоятельные условия, см. `THIRD_PARTY_NOTICES.md` и `rootshell-helper/THIRD_PARTY_NOTICES`. |
| LocalDevVPN **1.4.0 (1)**, `ea9a6f496fd2708f2b7924a890ad0fddf20c6de7` | Swift/SwiftUI, NetworkExtension для туннеля, App Intents для «Команд». | `Build.xcconfig`, `LocalDevVPN/VPNShortcuts.swift`, `TunnelProv/PacketTunnelProvider.swift`. В `LocalDevVPN.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` закреплён NavigationBackport 0.11.5. | Актуальный `LICENSE` — StosVPN License. Требует сохранить уведомления, явно указать авторство и использование исходного кода в производной работе. Для распространения проекта или существенно похожей копии под тем же или похожим названием/брендом требуется письменное разрешение. `LICENSE-old` содержит историческую MIT. |

[BariStore и лицензии](https://github.com/barismd/BariStore/tree/25f161c10df1f84af4bd06cad6ae1ff9b06fbf4f) · [rootshell и лицензии](https://github.com/kitknox/rootshell/tree/271a36cd3696ad1dbe9513a54257beee88633d50) · [Лицензия LocalDevVPN](https://github.com/jkcoxson/LocalDevVPN/blob/ea9a6f496fd2708f2b7924a890ad0fddf20c6de7/LICENSE)

BariStore закрепляет в `scripts/rootshell.mjs` файл worker из другой ревизии rootshell — `e160a75d088127f19054c49b81a59fe204f3c3c1`. В Xcode-проекте этой ревизии версия основного приложения **1.0.17 (182)**. Это привязка тестового инструмента к конкретному worker. Минимальная версия установленного у пользователя хоста и точная ревизия его ZIP из этих данных неизвестны. [Скрипт BariStore](https://github.com/barismd/BariStore/blob/25f161c10df1f84af4bd06cad6ae1ff9b06fbf4f/scripts/rootshell.mjs) · [Ревизия worker](https://github.com/kitknox/rootshell/tree/e160a75d088127f19054c49b81a59fe204f3c3c1)

## Что входит в FriendStore Core 0.0.4

| Этап | Компоненты | Источник учёта |
| --- | --- | --- |
| Исполнение | Собственные модули Swift, Foundation, SwiftUI, UIKit, Network, AppIntents, UserNotifications. Модули профиля и реестра написаны для FriendStore. Для ограниченного чтения Deflate и CRC используется системная zlib (libz в iOS, заголовки zlib1g-dev на Linux). | [XcodeGen](../project.yml) · [SwiftPM](../Package.swift) |
| Ресурсы | Шрифт IBM Plex Mono, SIL Open Font License 1.1. | [Текст лицензии](../Resources/Fonts/OFL.txt) |
| Сборка и тесты | Xcode 26.3, XCTest, XcodeGen, jq и стандартный runner GitHub Actions. Эти инструменты не встраиваются в IPA. | [Workflow](../.github/workflows/build.yml) · [Скрипт](../Scripts/build-ios.sh) |

Три исследованных проекта не включены в исполняемый файл или граф зависимостей. Опциональное взаимодействие с установленным LocalDevVPN настраивается пользователем в «Командах». Для чтения профиля достаточно Foundation и разрешения iOS на доступ к собственному bundle.

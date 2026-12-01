# Как устроен BariStore и что проверяет FriendStore

## Материал исследования

Распакованы архивы BariStore 1.2.3 и LocalDevVPN. Версии сверены с декларациями проектов, ревизии — с комментариями ZIP. Для rootshell использован публичный репозиторий, указанный владельцем. Приложенный ZIP rootshell превысил лимит передачи 32 МиБ, поэтому совпадение его содержимого с публичным коммитом не установлено. Анализ статический. Версии, зависимости, лицензии и ссылки на неизменяемые ревизии собраны в [реестре зависимостей](DEPENDENCIES.md).

## Приложение, среда выполнения и данные

Пути в таблице относятся к BariStore 1.2.3, кроме строк с явно указанным проектом. [Дерево исходников](https://github.com/barismd/BariStore/tree/25f161c10df1f84af4bd06cad6ae1ff9b06fbf4f)

| Компонент | Что видно в исходниках | Где проверить |
| --- | --- | --- |
| Вход и интерфейс | Rust-программа разбирает команду, запускает приложение и обслуживает локальный веб-интерфейс. Экран магазина реализован в HTML, CSS и JavaScript. | `src/main.rs`, функции `main`, `run` · `src/web.rs`, `serve` · `ui/index.html` |
| Состояние и каталог | Общий объект приложения хранит ход задачи, вопросы к пользователю и состояние настройки. Модели каталога описывают источник, приложение и доступные версии. Обновление каталога и обновление установленных записей — разные операции. | `src/app.rs`, `App`, `Task`, `Question`, `Setup`, `refresh_catalog` · `src/store.rs`, `Source`, `App`, `Version`, `refresh` |
| Среда исполнения | Целевая сборка — WebAssembly WASI Preview 1. Собственный исполнитель управляет задачами на одном потоке. Tokio предоставляет отдельные примитивы ввода-вывода и синхронизации. Адаптеры связывают гостевую программу с файлами, сетью и интерфейсом хоста. Есть отдельный нативный адаптер для разработки. | `.cargo/config.toml` · `Cargo.toml` · `src/rt/mod.rs`, `block_on`, `spawn` · `src/rootshell/{mod,files,osc,native}.rs` |
| Хост rootshell | Swift-класс создаёт WKWebView, а JavaScript worker исполняет гостевой модуль. Отдельные объекты посредничают при работе с файлами и сокетами, область доступных путей задаёт хост. | rootshell, `rootshell/Features/Wasm/{WasmRuntime,WasmProcess,WasmFilesystemBroker,WasmSocketBroker,WasmPathSandbox}.swift` · `Resources/Wasm/{wasm-host,wasm-worker}.js` |
| Локальные данные | Каталог выбирается через `BARISTORE_HOME` либо `~/.baristore` в области Documents хоста. Настройки хранятся в JSON, есть реестр установленных приложений и журнал. Для конфиденциальных данных применяется запись во временный файл, синхронизация и замена. Из этой функции нельзя вывести класс файловой защиты или факт шифрования ключом Keychain. | `src/state.rs`, `home`, `write_private`, `settings` · `src/install.rs`, `installed`, `save_installed` · `src/log.rs`, `line`, `recent` |
| Подготовка приложений | Модули раздельно представляют аккаунт и портал, структуру пакета и его подпись, связь с устройством и реестр. Здесь проходят границы доступа к учётным данным, материалу подписи и доверенному устройству. | `src/apple/{gsa,portal}.rs` · `src/sign/{bundle,codesign,p12}.rs` · `src/device/mod.rs` · `src/pairing/mod.rs` · `src/install.rs`, `Installed` |
| Обслуживание магазина | За обновление программы, локальный журнал и обработку иконок отвечают отдельные модули. | `src/update.rs`, `newer_available` · `src/log.rs`, `trim` · `src/icons.rs`, `prune` |

### Что означает срок в реестре BariStore

`Portal::profile` в `src/apple/portal.rs` получает байты профиля для команды и App ID. `profile_plist` в `src/sign/bundle.rs` извлекает XML-словарь. При подготовке пакета `prepare_and_sign` в `src/install.rs` читает `ExpirationDate` каждого обработанного bundle и выбирает ближайший срок. Поле `Installed.expires` хранит секунды Unix в реестре. `refresh_profiles` отдельно обрабатывает существующие записи, даты и результаты для пакетов и расширений. Запись реестра отражает обработку BariStore на определённый момент. Из неё нельзя установить, разрешит ли iOS последующий запуск. [Модель и расчёт](https://github.com/barismd/BariStore/blob/25f161c10df1f84af4bd06cad6ae1ff9b06fbf4f/src/install.rs)

### VPN, разрешения и время в фоне

- LocalDevVPN владеет системной конфигурацией своего туннеля. `TunnelManager` загружает настройки через `NETunnelProviderManager` и следит за изменениями статуса. Расширение `PacketTunnelProvider.startTunnel` применяет сетевые параметры. Возможности VPN объявлены приложением и расширением в `LocalDevVPN/LocalDevVPN.entitlements` и `TunnelProv/TunnelProv.entitlements`. Первичное добавление конфигурации может потребовать согласия пользователя. [Менеджер](https://github.com/jkcoxson/LocalDevVPN/blob/ea9a6f496fd2708f2b7924a890ad0fddf20c6de7/LocalDevVPN/ContentView.swift) · [Расширение](https://github.com/jkcoxson/LocalDevVPN/blob/ea9a6f496fd2708f2b7924a890ad0fddf20c6de7/TunnelProv/PacketTunnelProvider.swift)
- В `ControlLocalDevVPNIntent.perform` предусмотрены включение, выключение и переключение. Запрос на старт может завершиться до готовности маршрута. BariStore упоминает внешнее действие VPN в `docs/shortcut.md`. FriendStore может быть следующим действием пользовательской автоматизации. Внешняя команда и её разрешения остаются у LocalDevVPN. [App Intent](https://github.com/jkcoxson/LocalDevVPN/blob/ea9a6f496fd2708f2b7924a890ad0fddf20c6de7/LocalDevVPN/VPNShortcuts.swift)
- В rootshell `OpenLocalShellIntent.openAppWhenRun` установлен в `true`. В `rootshell/Info.plist` объявлены Bonjour и фоновые режимы location и remote-notification, в `rootshell/Entitlements/AppStore.entitlements` — группы контейнера, Keychain и Network Extension. Объявление возможности в проекте само по себе не подтверждает её выдачу конкретной подписи или доступность при блокировке. Для своего чтения профиля FriendStore обходится обычным файловым доступом к собственному bundle. [Интент хоста](https://github.com/kitknox/rootshell/blob/271a36cd3696ad1dbe9513a54257beee88633d50/rootshell/Features/AppIntents/OpenLocalShellIntent.swift)
- У BariStore есть собственный предел простоя веб-интерфейса — три минуты без активности страницы и задач, `src/web.rs::quit_when_idle`. Запланированные действия, Web Worker и внутренние механизмы живости исполнителя не задают бюджет фонового времени iOS. В FriendStore `supportedModes = .background` позволяет выполнять короткий вызов без открытия UI. Время запуска автоматизации, приостановку и завершение процесса определяет iOS. [Веб-сервис](https://github.com/barismd/BariStore/blob/25f161c10df1f84af4bd06cad6ae1ff9b06fbf4f/src/web.rs) · [Фоновый интент FriendStore](../Intents/CheckProfileExpiryIntent.swift)

## Сопоставление с FriendStore

| Задача | Аналог в BariStore | Возможность для обычного приложения iOS |
| --- | --- | --- |
| Интерфейс, состояния и история собственных операций | Веб-страница, `App`, `log.rs` | SwiftUI, Observation и Foundation уже используются в `Views/FriendStoreRootView.swift`, `Core/OperationRunner.swift` и `Core/JournalFile.swift`. |
| Проверить внешний HTTPS-адрес и записать файл | Сеть и файлы через ABI хоста | URLSession, Network.framework и FileManager работают в пределах приложения. См. `Core/Diagnostics.swift`, `Core/SystemDiagnostics.swift`. |
| Показать срок встроенного профиля | `profile_plist`, `Installed.expires` | Swift и Foundation читают вложенный plist своего bundle. Поддерживаемый формат и пределы описаны в `Profiles/ProfileEnvelope.swift`. |
| Предупредить пользователя | Действия в интерфейсе магазина | UserNotifications и App Intents доступны напрямую, первое требует разрешения на показ. См. `Profiles/ProfileMonitor.swift`. |
| Использовать существующий VPN | Внешняя команда LocalDevVPN | Для этой автоматизации нужна установленная сторонняя программа. Собственный VPN-провайдер потребовал бы отдельного расширения, разрешённых entitlements и согласия пользователя. |
| Исполнять сам BariStore | WASI-модуль с импортами rootshell | Для этого бинарника нужен совместимый хост и его ABI. Реализованные диагностики и чтение профиля таких зависимостей не имеют. |
| Управлять профилями других приложений, устанавливать произвольный IPA, продлевать собственную подпись | Слой портала, сертификатов и взаимодействия с устройством | Для обычного личного приложения отсутствует публичный API общего назначения для этих операций. Управляемая установка через MDM и отдельные программы распространения Apple имеют собственные условия. |

## Практические данные и границы вывода

В предоставленном журнале iPhone 13 с iOS 27.2.1 — 10 операций: 9 успешных и 1 ожидаемая ошибка. Семь запусков имеют источник App Intent, три — приложение. Из пяти комплексных тестов четыре вернули HTTP 200. Их **полная** средняя длительность — 378,94 мс (529,58, 301,66, 195,56 и 488,95 мс). Пятый завершился с URL-кодом −1009; это соответствует `URLError.notConnectedToInternet` (NSURLErrorDomain). Ключи проверки — `kind`, `source`, `outcome`, `durationMilliseconds`, `stages[].result`. [Модель этапа](../Models/StageRecord.swift)

Во всех пяти комплексных тестах прошли запись, чтение и удаление. В трёх перед записью зафиксировано `protectedDataAvailable = false`, а в пяти в результате записи — `NSFileProtectionCompleteUntilFirstUserAuthentication`. Доступ до первого разблокирования после перезагрузки требует отдельного опыта. Состояние экрана и автоматическое включение LocalDevVPN известны из наблюдений владельца. Журнал не содержит идентификатора активного VPN и результата обращения к службам установки. HTTP 200 подтверждает ответ тестового HTTPS-адреса. [Получение измерений](../Core/Diagnostics.swift) · [Протокол испытаний](LOCKED-TESTS.md)

**Предположения для следующего опыта.** Чтение встроенного профиля из App Intent может пройти в тех же условиях блокировки. Тестовый файл и встроенный профиль находятся в разных местах, поэтому проверка версии 0.0.3 на подписанном экземпляре обязательна. Доставка напоминания зависит от настроек уведомлений и режима фокусирования телефона. [Сценарии](PROFILE-ARCHITECTURE.md)

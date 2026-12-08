# Сборка и получение IPA

## Через GitHub Actions

1. Откройте вкладку **Actions** в репозитории FriendStore и выберите **FriendStore Core · iOS**. Кнопка **Run workflow** появится, когда файл workflow окажется в ветке по умолчанию и Actions будет включён.
2. Выберите ветку с нужными изменениями и нажмите **Run workflow**. В публичном репозитории сборка также запускается на Pull Request в `main` и при push в `feat/friendstore-mvp-0.1.0`.
3. Дождитесь успешного завершения задания `build`. В журнале выполнения видны версии Xcode и XcodeGen, итог XCTest и путь к IPA.
4. В разделе **Artifacts** скачайте `FriendStoreCore-0.1.0-unsigned` и распакуйте внешний ZIP. Внутри будет `FriendStoreCore-0.1.0.ipa`. Срок хранения артефакта — одни сутки.

Workflow использует стандартный `macos-15-intel`. GitHub предоставляет стандартные hosted runners бесплатно для публичных репозиториев. В приватном репозитории macOS расходует включённую квоту быстрее Linux. Для нулевого бюджета запускайте сборку там только при доступной бесплатной квоте и включённой блокировке платного расхода в настройках биллинга владельца. Учитывайте и квоту хранилища артефактов. Автоматическая сборка PR включена только для публичных репозиториев. [Условия GitHub Actions](https://docs.github.com/en/billing/concepts/product-billing/github-actions)

## Что проверяет сборка

Сначала CI выполняет переносимые XCTest на macOS через `xcrun swift test`. Затем XcodeGen создаёт `FriendStoreCore.xcodeproj` из `project.yml`. Скрипт выбирает доступный симулятор iPhone для SDK установленного Xcode 26.3, запускает схему `FriendStoreCore` и читает результат из свежего `.xcresult`. Успех требует хотя бы одного пройденного теста и отсутствия ошибок.

Затем `xcodebuild` собирает Release для `generic/platform=iOS` с отключённой подписью. Скрипт проверяет платформу iPhoneOS, исполняемый файл, метаданные App Intents и отсутствие профиля и каталога подписи приложения. Приложение вместе с модулями попадает в `Payload/FriendStoreCore.app` внутри IPA. Архив проверяется перед публикацией. Для этой сборки достаточно права чтения репозитория. Учётные данные Apple не требуются. [Конфигурация workflow](../.github/workflows/build.yml) · [Скрипт сборки](../Scripts/build-ios.sh)

Установите кандидат своим доступным способом и пройдите сценарии на физическом iPhone. Перед обновлением сохраните контрольные значения для проверки контейнера и срока профиля. [Испытания на устройстве](MVP-TESTS.md)

## Публикация владельцем

После приёмки и слияния проверенных изменений владелец открывает **Actions → FriendStore Core · iOS → Run workflow**, выбирает `main` и отмечает `publish`. Успешный job `build` обязателен. Задание `release` берёт IPA именно из этого запуска, проверяет архив, вычисляет SHA-256 и создаёт GitHub Release `v0.1.0` с IPA и файлом контрольной суммы. Существующий тег защищён от перезаписи. По умолчанию публикация выключена. Нужны включённые Actions и право записи релизов для задания публикации. Учётные данные Apple в workflow не используются.

## На компьютере разработчика

На Linux со Swift 6.2.x и заголовками zlib и OpenSSL (пакеты zlib1g-dev и libssl-dev в Ubuntu) тесты ядра запускаются из корня проекта.

```sh
swift test
```

SwiftPM собирает `FriendStoreModels`, переносимые части `FriendStoreKit` и `FriendStoreProfiles`, модуль `FriendStoreRegistry` с системной zlib и XCTest из `Tests/Core`. Для сетевых тестов используется `URLProtocol` с контролируемыми ответами. Сборку приложения, обработку метаданных App Intents и тест `Tests/iOS` выполняет Xcode на macOS.

Для локального запуска того же скрипта нужны совместимая macOS, Xcode 26.3, симулятор iOS 26.2, XcodeGen и jq.

```sh
export DEVELOPER_DIR=/Applications/Xcode_26.3.app/Contents/Developer
bash Scripts/build-ios.sh
```

Скрипт сохранит IPA в `build/` и отдельный результат тестов в `build/run.*/Tests.xcresult`. Для выбора конкретного установленного симулятора можно передать его UDID в `SIMULATOR_UDID`. Чтобы открыть проект для разработки, достаточно выполнить `xcodegen generate` в корне. На MacBook Pro 2017 с Ventura 13.7.8 Xcode 26.3 штатно не запускается, поэтому для него предусмотрена сборка через Actions. [Список версий Xcode и SDK](https://developer.apple.com/support/xcode/)

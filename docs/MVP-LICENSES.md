# Проверка прав и состава 0.1.0

## Что распространяет FriendStore

В составе IPA только код FriendStore (MIT), системные API Apple, системная zlib и шрифт IBM Plex Mono (SIL OFL 1.1, текст поставляется в Resources). На Linux для SHA-256 используется системная libcrypto OpenSSL; в iOS используется CryptoKit. XcodeGen (MIT), GitHub Actions checkout, upload-artifact и download-artifact (MIT), jq и XCTest — инструменты сборки или проверки. В проект не добавлены Rust, внешние xcframework, сторонние IPA, графика и исходники исследованных проектов. Привязка к опубликованным действиям отдельного установленного приложения не требует перелицензирования FriendStore. [LICENSE](../LICENSE) · [OFL](../Resources/Fonts/OFL.txt) · [SwiftPM](../Package.swift) · [iOS targets](../project.yml) · [Workflow](../.github/workflows/build.yml)

## SideInstaller 2.4.2

Ревизия ZIP — `7a8265a41c3af5bec4ae5d62fcf725e912b01121`. Собственная лицензия разрешает изучение и некоммерческое использование, изменение и распространение производного **исходного** кода с уведомлением, указанием изменений и атрибуцией «SideInstaller by FrizzleM». Коммерческое использование и перераспространение официальных сборок, включая переподписанные IPA, требуют письменного разрешения. Нулевой бюджет не даёт автоматического права распространять собранный производный IPA под MIT. Поддерживается использование отдельного приложения владельцем. [Лицензия §§2–4](https://github.com/FrizzleM/SideInstaller/blob/7a8265a41c3af5bec4ae5d62fcf725e912b01121/LICENSE.md)

В рабочем `rust-core/Cargo.lock` **439 позиций**. Для **434 registry-пакетов** получены архивы точных версий из static.crates.io, проверен SHA-256 из lockfile и прочитаны нормализованный Cargo.toml и имена вложенных лицензионных файлов. С двумя дополнительными lockfile из vendor получается **676 уникальных registry-версий**. CSV содержит выражение лицензии, имена файлов, контрольную сумму, происхождение записи и URL для каждой версии. Наличие в lockfile не означает линковку всех target/dev зависимостей в один IPA. Лицензию `ring` следует читать по указанному LICENSE и notices отдельных исходников. В дереве встречаются, в частности, MIT, Apache-2.0, BSD, ISC, Unicode-3.0 и специальные исключения. Выражения AND/OR и лицензионные файлы сохраняют значение для конкретной поставки. [Полный реестр](DEPENDENCY-LICENSES-010.csv) · [Манифест и patches](https://github.com/FrizzleM/SideInstaller/blob/7a8265a41c3af5bec4ae5d62fcf725e912b01121/rust-core/Cargo.toml)

| Локальная позиция рабочего lockfile | Данные в приложенном дереве | Решение |
| --- | --- | --- |
| sideinstaller_ffi 0.1.0 | Код хоста и FFI, специальная лицензия проекта | Используется только опубликованный контракт Shortcuts |
| idevice 0.1.63, isideload 0.2.22 | В обоих vendored Cargo.toml указано MIT; рабочий манифест накладывает локальные изменения | Отдельно установить происхождение патчей перед любым переносом |
| idevice-ffi 0.1.0 | В vendored манифесте отсутствует поле license. Включены C headers, в том числе в vendor/cpp | Нет самостоятельного подтверждения разрешения на весь набор файлов |
| apple-codesign-quick 0.1.0 | Vendored Cargo.toml указывает LGPL-2.1-or-later | Встраивание в статическую сборку требует отдельного анализа обязательств LGPL |

Внутри vendor этих архивов отсутствуют отдельные файлы LICENSE/COPYING. Лицензия верхнего уровня не заменяет проверку upstream, модификаций и уведомлений. Ни один из пяти компонентов не включён в FriendStore. [Исходные vendored манифесты](https://github.com/FrizzleM/SideInstaller/tree/7a8265a41c3af5bec4ae5d62fcf725e912b01121/rust-core/vendor)

## SideStore

Ревизия ZIP — `613382511840fe3a8bcbb604eeb16edee492ce8e`. Корневая лицензия — GNU AGPL v3. Поставка производного приложения требует соблюдения условий AGPL, включая предоставление соответствующего исходного кода в применимых случаях. Вставка такого кода в MIT-only продукт на условиях только MIT недопустима. Корневой Package.resolved закрепляет 13 SwiftPM-зависимостей. Их лицензионные файлы проверены в точных ревизиях; ссылки приведены ниже. [AGPL](https://github.com/SideStore/SideStore/blob/613382511840fe3a8bcbb604eeb16edee492ce8e/LICENSE) · [Закреплённый состав](https://github.com/SideStore/SideStore/blob/613382511840fe3a8bcbb604eeb16edee492ce8e/AltStore.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved)

| Пакет | Файл в закреплённой ревизии |
| --- | --- |
| AnisetteKit | [AGPL v3](https://github.com/mahee96/AnisetteKit/blob/db8b41022697b6c19be8a5f01a1ce834145a2a26/LICENSE) |
| CodeSignKit | [AGPL v3](https://github.com/mahee96/CodeSignKit/blob/d0c67710fda9a2646b9e829cb2cf443892728371/LICENSE) |
| GSACryptoKit | [AGPL v3](https://github.com/mahee96/GSACryptoKit/blob/eae2590eaf17fe98ce9c76b3ec2bd42b780eb123/LICENSE) |
| KeychainAccess | [MIT](https://github.com/kishikawakatsumi/KeychainAccess/blob/e0c7eebc5a4465a3c4680764f26b7a61f567cdaf/LICENSE) |
| libdeflate | [MIT](https://github.com/SideStore/libdeflate/blob/da6c7dae03b78dc71af973664575e4209786fbfe/COPYING) |
| MarkdownKit | [MIT](https://github.com/bmoliveira/MarkdownKit/blob/39ea7a3fc7e65bcafe55152592b834859be574a5/LICENSE) |
| Nuke | [MIT](https://github.com/kean/Nuke/blob/30f7a7e72e0607d304fbf69c799474bd5fb6d1ce/LICENSE) |
| RemotePairingKit | [AGPL v3](https://github.com/mahee96/RemotePairingKit/blob/e3f70d16c0c551540a533a39d540e78e5b0a60a8/LICENSE) |
| SemanticVersion | [Apache-2.0](https://github.com/SwiftPackageIndex/SemanticVersion/blob/ea8eea9d89842a29af1b8e6c7677f1c86e72fa42/LICENSE) |
| Starscream | [Apache-2.0](https://github.com/daltoniam/Starscream/blob/c6bfd1af48efcc9a9ad203665db12375ba6b145a/LICENSE) |
| swift-asn1 | [Apache-2.0](https://github.com/apple/swift-asn1/blob/9f542610331815e29cc3821d3b6f488db8715517/LICENSE.txt) |
| swift-crypto | [Apache-2.0](https://github.com/apple/swift-crypto/blob/bb4ba815dab96d4edc1e0b86d7b9acf9ff973a84/LICENSE.txt) |
| ZIPFoundation | [MIT](https://github.com/weichsel/ZIPFoundation/blob/22787ffb59de99e5dc1fbfe80b19c97a904ad48d/LICENSE) |

Gitlinks в `Dependencies` ведут к minimuxer `f7799c48a95a09ec4c94a8df58b0a55e0d8bb2bb` (AGPL v3, на этой ревизии содержит также Swift-пакеты Common и DeviceGateway) и SideSign `752d1ef602aa792a432ffa1e71646dc1ecf7363c` (корневая лицензия в этой ревизии не найдена). Получены деревья по SHA; пустые каталоги субмодулей в GitHub ZIP сами по себе не дают прав. Манифесты SideSign, CodeSignKit, GSACryptoKit и minimuxer ссылаются также на пакеты из таблицы. [minimuxer](https://github.com/SideStore/minimuxer/tree/f7799c48a95a09ec4c94a8df58b0a55e0d8bb2bb) · [SideSign](https://github.com/SideStore/SideSign/tree/752d1ef602aa792a432ffa1e71646dc1ecf7363c)

Отдельные бинарные зависимости обнаружены по `binaryTarget`. Ниже указана лицензия репозитория по тегу. Для переноса каждого готового бинарника требовалась бы также проверка его состава, notices и воспроизводимости: она не установлена, права на их включение в FriendStore не подтверждены.

| Ссылка манифеста | Закреплённый бинарный источник | Объявленные условия |
| --- | --- | --- |
| AnisetteKit | [Unicorn 2.1.4-xcf-a53ddc9](https://github.com/mahee96/unicorn/blob/2.1.4-xcf-a53ddc9/COPYING) | GPL v2 в COPYING |
| GSACryptoKit, RemotePairingKit, CodeSignKit | [OpenSSL 3.6.2000](https://github.com/krzyzanowskim/OpenSSL/blob/3.6.2000/LICENSE.txt) | Apache-2.0 для OpenSSL 3 |
| minimuxer | [EMProxy v0.9.3](https://github.com/SideStore/em_proxy/blob/v0.9.3/LICENSE) | AGPL v3 |
| DeviceGateway | [idevice v0.1.68-ss-3e55c84](https://github.com/SideStore/idevice/tree/v0.1.68-ss-3e55c84) · [libimobiledevice 1.4.0-ss-0f88f7b](https://github.com/SideStore/libimobiledevice-xcframework/tree/1.4.0-ss-0f88f7b) | MIT и LGPL-2.1 соответственно |

## BariStore, LocalDevVPN и прежний хост

BariStore 1.3.6 (`be000f8d6f81f7d0b6681bb3a52b029f1ec20e0f`) — MIT. Для Python 3.13 в a-Shell используются stdlib (лицензия PSF с отдельными уведомлениями), поставляемые хостом cryptography 3.4.8 (Apache-2.0 OR BSD-3-Clause) и Pillow (MIT-CMU). Публичные сертификаты Apple и условия среды рассматриваются отдельно. В тестовых Cargo.toml перечислены smoltcp (0BSD), num-bigint, sha2, rand, plist (MIT OR Apache-2.0 по notices). Для тестовых peers не приложен lockfile, поэтому точные транзитивные версии их исторической сборки не установлены. Точные версии всего дистрибутива a-Shell из архива гостевого приложения также не следуют. [MIT и notices](https://github.com/barismd/BariStore/blob/be000f8d6f81f7d0b6681bb3a52b029f1ec20e0f/THIRD_PARTY_NOTICES.md)

LocalDevVPN 1.4.0 использует специальную StosVPN License и NavigationBackport 0.11.5 (MIT). В FriendStore не поставляется VPN extension или копия бренда. Прежний хост rootshell изучался по отдельной публичной ревизии; он не входит в выбранную архитектуру. [Лицензия LocalDevVPN](https://github.com/jkcoxson/LocalDevVPN/blob/ea9a6f496fd2708f2b7924a890ad0fddf20c6de7/LICENSE) · [Лицензия NavigationBackport](https://github.com/johnpatrickmorgan/NavigationBackport/blob/5baf99855f6a0a02022f9b479cc41ad99a8e070c/LICENSE) · [Историческое исследование](DEPENDENCIES.md)

# PingVela Core

Библиотека Rust хранит историю в SQLCipher, индексирует тексты и авторов через SQLite FTS5 и ведёт отметку прочтения по каждому чату. Нативный интерфейс описан в [pingvela_core.h](include/pingvela_core.h). Библиотека собирается как статическая и динамическая.

## Сборка и проверка

Нужны Rust с Cargo, компилятор C, Perl и make для сборки SQLCipher и OpenSSL из исходников зависимостей.

```sh
cargo fetch --manifest-path core-rust/Cargo.toml --locked
cargo build --manifest-path core-rust/Cargo.toml --offline --locked --release
cargo test --manifest-path core-rust/Cargo.toml --offline --locked
core-rust/tests/smoke-macos.sh
```

Первому `cargo fetch` нужен доступ к реестру Cargo или заранее заполненный кеш. После него приведённые команды сборки и тестирования работают офлайн. C-тест связывается с динамической библиотекой и вызывает её на macOS. Сборка для остальных платформ требует их SDK и проверки на целевых устройствах.

## Использование

Клиент вызывает `pv_core_open` с путём к базе, идентификатором аккаунта и 32-байтовым ключом, созданным криптографическим генератором. Для идентификатора подходит сочетание платформы и стабильного ID аккаунта, например `telegram:42`. Клиент хранит ключ в системном хранилище и задаёт права доступа к каталогу базы. С одним файлом и ключом можно открыть несколько аккаунтов. Каждый дескриптор ограничен своим аккаунтом. Если требуется независимая криптографическая изоляция, используйте отдельный файл и ключ на аккаунт.

Передавайте в `pv_core_call` JSON в UTF-8. Ответ содержит `ok` и поле `data` при успехе, либо `ok: false` и код `error` при ошибке. Полученную строку освобождайте через `pv_core_free`. По завершении работы закройте дескриптор через `pv_core_close`.

| Операция | Поля запроса | Поля результата |
| --- | --- | --- |
| `put` | `chat`, `messages` из максимум 1000 объектов с `id`, `t`, `author`, `body` и необязательным `meta` | `written` |
| `history` | `chat`, необязательные `before` и `take` | `messages`, `next` |
| `search` | `query`, необязательные `chat`, `before` и `take` | `messages`, `next` |
| `mark_read` | `chat`, `id` | `advanced` |
| `read_state` | `chat` | `cursor` |

```json
{"op":"put","chat":"abc","messages":[{"id":"xyz","t":1786796849000,"author":"Анна","body":"Проверка поиска","meta":{"reply":null}}]}
```

`t` — время сообщения в миллисекундах Unix. `put` записывает пакет одной транзакцией. Повторный `put` с тем же `id` в чате обновляет автора, текст и метаданные, сохраняя исходные `t` и `row`. Сообщения возвращаются от новых к старым по паре `(t, row)`. Передайте `next` в следующем запросе как `before`, сохранив параметры поиска и чат. Значение `next: null` означает, что следующая страница отсутствует. По умолчанию возвращается до 50 сообщений, допустимый размер страницы от 1 до 200.

`search` ищет последовательность токенов по тексту и имени автора, без учёта регистра. При отсутствии `chat` поиск охватывает все чаты текущего аккаунта. `mark_read` двигает отметку вперёд до известного сообщения. Для устаревшего или неизвестного сообщения возвращается `advanced: false`. До первой успешной отметки `read_state` возвращает `cursor: null`. Сетевую синхронизацию истории и отметок выполняет клиент.

## Swift на iOS и macOS

С установленным Xcode добавьте цели Rust, затем соберите XCFramework.

```sh
rustup target add aarch64-apple-darwin x86_64-apple-darwin \
  aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios
cargo fetch --manifest-path core-rust/Cargo.toml --locked
core-rust/scripts/build-xcframework.sh
swift test --package-path core-rust
```

Скрипт формирует `core-rust/target/PingVelaCore.xcframework` со статическими библиотеками для macOS (arm64 и x86_64), iOS (arm64) и симулятора iOS (arm64 и x86_64). Добавьте локальный Swift-пакет из `core-rust/` в Xcode и подключите продукт `PingVelaStorage`. Его API поддерживает типизированные метаданные сообщений через `Codable`. Пакет принимает ключ и URL базы от приложения. Пример теста Swift находится в [PingVelaStorageTests.swift](tests/PingVelaStorageTests/PingVelaStorageTests.swift).

Для запуска XCTest в установленном симуляторе используйте его идентификатор из `xcrun simctl list devices available`.

```sh
cd core-rust
xcodebuild -scheme PingVelaStorage -destination "id=<ID симулятора>" test
```

## Сборка для Android

Скрипт использует Android NDK r28+ на macOS или Linux x86_64. Сборка на CI использует NDK 28.2.13676358. Библиотеки рассчитаны на Android API 23 и выше.

```sh
export ANDROID_NDK_HOME=/path/to/ndk/28.2.13676358
rustup target add aarch64-linux-android x86_64-linux-android
cargo fetch --manifest-path core-rust/Cargo.toml --locked
core-rust/scripts/build-android.sh
```

Перенесите каталоги из `core-rust/target/android-release/jniLibs` в `src/main/jniLibs` вашего Android-модуля. В каждом каталоге ABI лежат `libpingvela_core.so` и `libpingvela_storage.so`. JNI-библиотека экспортирует методы `io.pingvela.storage.EncryptedHistory` и загружает ядро через зависимость ELF. Сборка TDLib выполняется отдельно.

## Сборка для Windows

В PowerShell на Windows x64 нужны Rust MSVC, Visual Studio Build Tools с компонентом «Разработка классических приложений на C++», Windows SDK и Perl из Strawberry Perl.

```powershell
rustup target add x86_64-pc-windows-msvc
cargo fetch --manifest-path core-rust/Cargo.toml --locked
./core-rust/scripts/build-windows.ps1
```

В `core-rust/target/windows-release` сохраняются DLL, библиотека импорта, статическая библиотека и C-заголовок. Для .NET положите `pingvela_core.dll` рядом с исполняемым файлом приложения.

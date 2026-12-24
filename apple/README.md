# PingVela для Apple

Swift Package для iOS 15+ и macOS 12+. Продукт `PingVela` предоставляет типизированный async SDK для HTTP и локальных транспортов. Продукт `PingVelaTelegram` добавляет локальный TDLib.

[Пакет iOS для прямой работы с MAX и WhatsApp](mobile/README.md) добавляет продукт PingVelaDirect.

## HTTP

Добавьте каталог `apple` как локальный Swift Package в Xcode и подключите продукт `PingVela`.

```swift
import PingVela

let transport = try HTTPTransport(
    baseURL: URL(string: "https://gateway.example.org")!,
    token: tokenFromKeychain
)
let api = PingVela(transport: transport)
let accounts = try await api.accounts()
let accountAPI = api.scoped(to: UUID(uuidString: accounts[0].id)!)
let chats = try await accountAPI.chats(.init(take: 30))
if let chat = chats.first {
    let messages = try await accountAPI.messages(key: chat.key)
}
```

Адрес указывается без `/v1`. HTTP разрешён только для loopback. Перенаправления отключены, cookies и кэш отключены. Токен храните в Keychain. Методы записи требуют разрешения шлюза. Для загрузки файла действует предел 24 МиБ. `avatar` и `download` возвращают `BinaryPayload` с полями `base64` и `data`. Ошибки шлюза представлены `PingVelaError` с кодом и HTTP-статусом.

Создание и удаление аккаунта доступны через `createAccount` и `removeAccount`. Для авторизации вызывайте `auth(account:op:fields:)` с операциями `begin`, `answer`, `poll`, `forget`. Отображайте поля из `AuthState.fields`, QR из `qr` и повторяйте `poll` при `wait == true`.

## Локальный Telegram

Подключите продукт `PingVelaTelegram`. TDLib необходимо собрать и включить в приложение отдельно. Для macOS можно передать путь к `libtdjson.dylib`. На iOS используйте подписанный встроенный framework или статически связанные символы с доступом через `dlopen(nil, ...)`. Бинарники TDLib в пакет не входят. Символы должны быть доступны через `dlsym`.

```swift
import PingVela
import PingVelaTelegram

let accountID = UUID() // Сохраните и используйте при следующих запусках.
let config = try TelegramConfiguration(
    account: accountID,
    apiID: telegramAPIID,
    apiHash: telegramAPIHash,
    databaseEncryptionKey: persistentRandom32Bytes,
    databaseDirectory: accountDatabaseDirectory,
    filesDirectory: accountFilesDirectory
)
let td = try NativeTDJSONClient() // macOS: NativeTDJSONClient(libraryPath: path)
let local = TelegramTransport(client: td, configuration: config)
let api = PingVela(transport: local).scoped(to: accountID)
let state = try await api.auth(account: accountID, op: .begin)
// Ответы содержат phone, code, password, email или code для email.
// Для QR передайте fields: ["method": "qr"] и опрашивайте состояние.
await local.close()
```

Создавайте отдельный случайный 32-байтовый ключ для каждого аккаунта с помощью системного генератора и сохраняйте его в Keychain. Повторно используйте ключ и каталоги при открытии существующей базы. Не записывайте ключ, API hash и ответы авторизации в журналы. Каталоги должны быть доступны приложению на запись. `forget` вызывает удалённый выход из Telegram через TDLib; `close()` освобождает клиент без запроса выхода. Локальный транспорт обслуживает один аккаунт. Создание и удаление локальных профилей выполняет приложение. Отметка прочитанного без `remote` хранится в памяти до закрытия клиента.

## Проверка

```sh
cd apple
swift test
xcodebuild -scheme PingVelaTelegram -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

Тесты используют URLProtocol и имитацию TDLib. Для проверки загрузки настоящей библиотеки задайте `PINGVELA_TDLIB_PATH` перед `swift test`. Тест выполняет только `getAuthorizationState` и не входит в аккаунт.

## Вложения и обновления

Вызовы avatar и download доступны также в локальном Telegram. Для изображения используйте данные из BinaryPayload.data, а для воспроизведения подберите декодер по формату файла. Поле mimeType может отсутствовать. Для записи голоса подготовьте моно Ogg Opus в приложении и вызовите `try await api.upload(key: key, name: "voice.ogg", data: bytes, kind: .voice, duration: 5)`. Длительность задаётся в секундах. Для фото укажите .photo, для музыки .audio. После сетевого тайм-аута результат загрузки может остаться неподтверждённым, а исходник — во временном каталоге до очистки системой.

Для наблюдения используйте `try await api.changes(since: cursor, waitMs: 15000)`. На первом вызове передайте nil. При changed=true обновите интерфейс, затем запомните новый cursor. Поддерживаются локальные адаптеры и HTTP. Для передачи отметки прочтения в мессенджер вызывайте markRead с remote=true только после отображения сообщения.

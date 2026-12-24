# PingVela SDK для Android и Windows JVM

SDK предоставляет синхронный API для PingVela Gateway и для провайдеров, работающих в том же процессе. Основной JAR не требует внешних библиотек.

## Сборка

Установите JDK 17 или 21. Команды запускаются из корня репозитория.

- macOS и Linux — `./android/build.sh test`
- Windows PowerShell — `.\android\build.ps1 -Test`

Для сборки без тестов уберите `test` или `-Test`. Результат — `android/build/pingvela.jar`. На JVM добавьте его в classpath. В приложении Android скопируйте JAR в `app/libs` и добавьте в `app/build.gradle.kts`:

```kotlin
dependencies {
    implementation(files("libs/pingvela.jar"))
}
```

Для HTTP добавьте разрешение `android.permission.INTERNET` в манифест. Сетевые вызовы выполняйте в рабочем потоке. Провайдер использует HTTPS, а HTTP допускается для `localhost`, `127.0.0.1` и `[::1]`. При локальном HTTP приложение Android должно разрешать незашифрованный трафик для своего loopback-адреса согласно настройкам приложения.

## Использование из Kotlin

```kotlin
import io.pingvela.sdk.HttpTransport
import io.pingvela.sdk.PingVela
import java.util.UUID

val api = PingVela(HttpTransport(gatewayUrl, token))
val account = api.listAccounts().first()
val client = api.account(UUID.fromString(account.id))
val chat = client.chats().first()
val messages = client.messages(chat.key)
```

`PingVela` поддерживает списки чатов и сообщений, поиск, статусы источников, отправку текста с ответом, отметку о прочтении и реакции. `listAccounts`, `createAccount`, `auth` и `removeAccount` управляют аккаунтами. Для `auth` передайте UUID, команду из `PingVela.AuthOp` и карту полей. Код и HTTP-статус ошибки доступны в `PingVelaException.code` и `PingVelaException.status`.

Свой провайдер можно передать в конструктор как `Transport`. Он получает путь относительно `/v1/` и карту полей запроса и возвращает значение `data` в виде коллекции Java или примитива. Например, `status` возвращает список карт, а `send` — карту с полем `note`.

## Telegram без отдельного сервера

В JAR включены Telegram, NativeTd и Td из пакета `io.pingvela.local`. Для этого режима приложению нужны две нативные библиотеки на каждую ABI. Соберите libtdjson.so с JSON-интерфейсом по [инструкции TDLib для Android](https://github.com/tdlib/td/blob/master/example/android/README.md). Положите файлы в отдельный каталог вида `tdlib/arm64-v8a/libtdjson.so`. Подключите `android/local/CMakeLists.txt` через Android Gradle externalNativeBuild и передайте аргумент CMake `-DTDJSON_ROOT=/абсолютный/путь/к/tdlib`. CMake собирает libpingvela_td.so. При собственной схеме сборки включите обе библиотеки и их нативные зависимости в APK. Для R8 сохраните имена JNI-методов класса `io.pingvela.local.NativeTd`. Системное разрешение INTERNET нужно и для прямого подключения к Telegram.

```kotlin
import io.pingvela.local.NativeTd
import io.pingvela.local.Telegram
import io.pingvela.sdk.PingVela

// Выполнять вне UI-потока. UUID и случайный ключ сохраняются между запусками.
val td = NativeTd.open(context.noBackupFilesDir, slotId, apiId, apiHash, databaseKey)
val api = PingVela(Telegram(slotId, td))
val state = api.auth(slotId, PingVela.AuthOp.BEGIN, emptyMap())
val account = api.account(slotId)
// После всех операций с профилем
td.close()
```

Используйте разные UUID и ключи для каждого аккаунта. databaseKey — 32 случайных байта в стандартном Base64 с дополнением и без переноса строк. Защитите ключ с помощью Android Keystore. Для каждого профиля используйте свой экземпляр NativeTd и Telegram. Подключение профилей создаёт приложение, поэтому локальный транспорт не реализует createAccount и removeAccount.

При входе отображайте поля из state.fields и передавайте введённые значения в ANSWER по их id. Для QR передайте `mapOf("method" to "qr")`. Локальный QR содержит ссылку, которую нужно закодировать в QR-изображение. Запрашивайте POLL до step=ready. FORGET вызывает logOut в Telegram. Для обычного завершения приложения достаточно close.

Локальные списки запрашивают до 100 записей за вызов. Фильтр unread проверяет загруженную выборку. Локальная отметка прочтения действует до закрытия клиента. Укажите remote=true, чтобы отправить её в Telegram. Для MAX и WhatsApp используйте [локальный AAR](mobile/README.md) или HTTP-транспорт. При ошибке отправки не повторяйте её без проверки истории.

`sh android/local/smoke-mac.sh` проверяет JNI на macOS с установленной в проекте TDLib. Проверка не требует аккаунта. Для выпуска Android-приложения дополнительно проверьте сборку и вход на целевых устройствах.

## Медиа и синхронизация

`avatarBytes(key)` возвращает фотографию чата, а `downloadBytes(key, id, index)` — содержимое вложения. Индекс берётся из `message.files`. Используйте `mimeType`, если он указан, для отображения изображения или воспроизведения аудио. `uploadBytes` принимает имя, байты, подпись, идентификатор сообщения для ответа, вид файла и длительность в целых секундах. Поддерживаемые виды — `photo`, `audio`, `voice`, `video` и `document`. Для `voice` передайте моно Ogg Opus и положительную длительность. SDK передаёт готовые байты. Захват и кодирование аудио выполняет приложение. Максимальный размер одной передачи — 24 МиБ. Для функций работы с байтами и локальными медиа требуется Android API 26 или новее.

Локальный TDLib сохраняет загруженные файлы в закрытом каталоге профиля. Исходники отправляемых сообщений хранятся в отдельном каталоге с лимитом 96 МиБ до завершения загрузки в Telegram. Неопределённый результат запроса может оставить исходник для повторной отправки TDLib. После проверки незавершённых отправок приложение может очистить каталог `upload-spool` закрытого профиля.

Метод `changes(since, waitMs)` в HTTP и локальном Telegram возвращает `cursor` и `changed`. Сохраните курсор и передайте его при следующем запросе. При `changed=true` обновите список чатов и открытые сообщения. Максимальное ожидание — 20 секунд. Локальный TDLib отслеживает обновления чатов, сообщений, статусов чтения и авторизации. Курсор относится к текущему экземпляру клиента. При его закрытии ожидающий вызов завершается с кодом `WATCH_CLOSED`. Во время ожидания можно запрашивать чаты, историю и выполнять действия из других потоков.

# Telegram на Mac

Подключите к проекту продукты Swift Package `PingVela` и `PingVelaTelegram`. Положите три файла `.dylib` из этой папки вместе в `Contents/Frameworks` и подпишите их той же командой разработчика, что и приложение. Скопируйте лицензии из этой папки в ресурсы приложения. Приложенные библиотеки TDLib 1.8.71 и OpenSSL 4.1.1 рассчитаны на Apple Silicon и macOS 27+. При смене платформы нужна совместимая сборка TDLib и её зависимостей. MAX и WhatsApp работают отдельно через `PingVelaDirect`.

Владелец приложения регистрирует его в [Telegram](https://my.telegram.org/apps). В PingVela для Mac при первом подключении Telegram заполните API ID и API hash. Они хранятся в Связке ключей Mac для всех профилей Telegram. Не включайте реквизиты, QR-ссылки, коды входа, телефоны, пароли или ключи базы в инструкции, журналы и исходный код.

Для каждого профиля сохраните уникальный UUID, случайный 32-байтный ключ в Keychain и отдельные приватные каталоги базы и файлов. Исключите их из резервного копирования. TDLib применяет ключ к базе данных. Загруженные файлы могут оставаться на диске открытым текстом. Секретные чаты отключены.

```swift
import Foundation
import PingVela
import PingVelaTelegram

func openTelegram(id: UUID, apiID: Int, apiHash: String,
                  key: Data, profileDirectory: URL) throws -> TelegramTransport {
    guard let frameworks = Bundle.main.privateFrameworksURL else {
        throw PingVelaError("TDLIB_UNAVAILABLE")
    }
    let config = try TelegramConfiguration(
        account: id, apiID: apiID, apiHash: apiHash, databaseEncryptionKey: key,
        databaseDirectory: profileDirectory.appendingPathComponent("db").path,
        filesDirectory: profileDirectory.appendingPathComponent("files").path)
    let client = try NativeTDJSONClient(
        libraryPath: frameworks.appendingPathComponent("libtdjson.dylib").path)
    return TelegramTransport(client: client, configuration: config)
}
```

1. Создайте клиент через `let api = PingVela(transport: transport).scoped(to: id)`. Для восстановления используйте `try await api.auth(account: id, op: .begin)`.
2. На шаге `phone` передайте `.answer` с полем `phone` в международном формате или с `["method": "qr"]`. На шаге `qr` локально закодируйте строку `state.qr` в QR, пока `wait == true` вызывайте `.poll` с паузой и обновляйте изображение при смене ссылки.
3. На шагах `code`, `emailCode`, `email`, `password` передайте через `.answer` соответственно поле `code`, `code`, `email`, `password`. На `ready` запрашивайте чаты, сообщения и изменения. Не опрашивайте `receive` самостоятельно.
4. Вызывайте `markRead` с удалённым подтверждением только для прочитанного пользователем чата и последнего показанного сообщения. Статус отправки `accepted` означает подтверждение отправки TDLib. Доставка и прочтение получателем отдельно не отслеживаются.
5. Для сохранения сеанса вызовите `await transport.close()`. При явном выходе пользователя сначала запросите `.forget` и проверьте результат, затем закройте транспорт. Удаление локальной папки само по себе не отзывает удалённую сессию.

Проверка без данных владельца из каталога `apple` после сборки SDK выполняется командой `PINGVELA_TDLIB_PATH="$PWD/../releases/PingVelaMacSDK/Telegram/libtdjson.dylib" swift test --filter Telegram`. Нативная проверка ограничивается запросом состояния TDLib до ввода реквизитов.

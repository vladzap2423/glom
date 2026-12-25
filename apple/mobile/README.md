# PingVela Direct для iOS 15+

Распакуйте архив pingvela-ios и добавьте его локальным Swift Package в Xcode. Подключите продукты PingVela и PingVelaDirect. Бинарный PingVelaMobile.xcframework уже входит в этот пакет. При сборке из исходников выполните mobile/build-apple.sh и mobile/package-apple.sh.

```swift
import Foundation
import PingVela
import PingVelaDirect

func openProfile(directory: URL, profileID: UUID, isNew: Bool) throws -> GoBridgeTransport {
    let keys = try KeychainMasterKey()
    let key: Data
    if isNew {
        key = try keys.loadOrCreate(profileID)
    } else {
        guard let existing = try keys.load(profileID) else { throw PingVelaError("KEY_MISSING") }
        key = existing
    }
    return try GoBridgeTransport.openMobile(provider: .max, directory: directory,
                                             slot: profileID, key: key)
}

func begin(_ transport: GoBridgeTransport) async throws -> AuthState {
    let api = PingVela(transport: transport)
    return try await api.auth(account: transport.slot, op: .begin)
}
```

Для WhatsApp выберите .whatsapp. Используйте отдельный UUID и приватный каталог приложения, исключённый из резервных копий. Сохраните UUID для повторного открытия. Вызовите auth с .poll до появления QR, запроса пароля или ready. Вызовы открытия и закрытия выполняйте вне главного потока. Для работы с чатами используйте `PingVela(transport: transport).scoped(to: transport.slot)`. При закрытии вызовите `try transport.close()`. Для остальных профилей откройте собственные транспорты. Telegram подключается отдельно через PingVelaTelegram с TDLib.

## Telegram и большие файлы через Direct

Вызовите `GoBridgeTransport.openTelegram(directory:slot:key:library:apiID:apiHash:)` для отдельного UUID и 32-байтного ключа из Keychain. Параметр `library` указывает на подписанный исполняемый файл TDLib в составе приложения. Для iOS нужна собственная совместимая сборка динамического фреймворка TDLib. В XCFramework ядра она не включена. Не открывайте тот же профиль через другой транспорт одновременно. База TDLib защищена ключом, но скачанные файлы TDLib могут оставаться в открытом виде.

Метод `transport.uploadStream(key:name:source:size:)` читает из открытого FileHandle. Для получения файла используйте `transport.downloadStream(key:id:destination:)`. Передайте обработчик `progress` для прогресса по фазам. Владельцем файловых дескрипторов остаётся приложение. После отмены или ошибки удалите частично записанный результат. При SEND_UNCONFIRMED сверьтесь с историей перед новой попыткой. См. CORE.md в архиве SDK.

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

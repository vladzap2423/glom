# PingVela Direct для macOS 13+

Откройте каталог `releases/PingVelaMacSDK` как локальный Swift Package в Xcode и подключите продукты `PingVela` и `PingVelaDirect`. Бинарный `PingVelaMobile.xcframework` содержит срезы arm64 и x86_64.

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

### Сборка из исходников

Понадобятся Xcode с macOS SDK и Go версии из `mobile/go.mod`. Из корня репозитория выполните:

```sh
(cd mobile && go install golang.org/x/mobile/cmd/gomobile golang.org/x/mobile/cmd/gobind)
export PATH="$(go env GOPATH)/bin:$PATH"
mobile/build-macos.sh
```

`KeychainMasterKey` использует связку ключей Data Protection. Если macOS возвращает ошибку отсутствия entitlement, SDK создаёт запись в стандартной связке ключей пользователя. Поиск и удаление также проверяют стандартную связку, если запись отсутствует в Data Protection. Сохраняйте идентичность подписи при обновлении приложения, чтобы macOS могла предоставить доступ к уже созданным записям. Зависимости и их лицензии перечислены в `NOTICES.txt`.

### Telegram

В SDK есть отдельный продукт `PingVelaTelegram`. Инструкция по подключению и ограничения приложенных библиотек приведены в [Telegram/README.md](Telegram/README.md). Для скрипта упаковки Telegram нужен Homebrew с доступом к указанным в `scripts/package-telegram-macos.sh` версиям пакетов на Apple Silicon с macOS 27. Скрипт загружает их в кэш, проверяет SHA-256 и извлекает библиотеки без глобальной установки.

### Номер профиля

После входа или восстановления связи вызовите `try await api.scoped(to: profileID).accountPhone()`. Метод возвращает международный номер владельца текущего аккаунта или `nil`, если он недоступен. Поле не входит в ответы `status()`. Проверяйте связь отдельно, храните номер в пределах профиля и исключите его из журналов и аналитики.

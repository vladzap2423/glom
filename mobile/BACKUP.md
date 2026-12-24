# Защита вложений и резервных копий на Android и iOS

После успешного download адаптеры MAX и WhatsApp сохраняют загруженное вложение в каталоге профиля media. Для каждого профиля используются отдельные ключи AES-GCM и HMAC. Имя файла скрывает название вложения. При чтении проверяются чат, сообщение и текущие данные вложения. При отсутствии места кеширование может быть пропущено. Аватары и исходники, выбранные для отправки из галереи, в кеш не входят.

Кеш вмещает до 512 файлов и 256 МиБ на профиль. Одно вложение ограничено 24 МиБ. В рабочем профиле при обращении к файлу через семь дней он считается устаревшим. Удаление сообщения прекращает доступ через SDK. Очистка данных при смене аккаунта удаляет кеш. Исчезающие вложения WhatsApp не кешируются. При восстановлении отсчёт семи дней отключён для просмотра сохранённых вложений. Архив содержит локальную базу и зашифрованные файлы кеша на момент экспорта, включая возможные устаревшие блоки и недоступные через SDK файлы. Содержимое медиа, которое ни разу не загружали или которое уже вытеснено, восстановить нельзя.

## Создание копии

1. Сохраните идентификатор UUID и название сервиса вместе с описанием архива. Создайте случайный 32-байтовый ключ восстановления системным генератором. Вынесите ключ восстановления в защищённое хранилище, доступное при потере телефона. Не используйте пароль как ключ. Архив содержит ключ профиля в зашифрованном виде. Владелец ключа восстановления сможет получить и ключ профиля.
2. Закройте транспорт, остановите доступ из других процессов и выполняйте операции в фоновом потоке. Укажите новый файл в приватном каталоге приложения вне папки UUID. Для передачи через системный диалог экспортируйте готовый зашифрованный файл.
3. Проверьте копию восстановлением в отдельном каталоге. При ошибке исходные данные сохраняются. Пароли, ключи и QR в журналы не записывайте.

### Android

```java
byte[] recovery = new byte[32];
new java.security.SecureRandom().nextBytes(recovery);
// Сохраните recovery отдельно до экспорта.
byte[] profile = keys.load(slot);
if (profile == null) throw new java.io.IOException("KEY_MISSING");
try {
    MobileBackup.exportProfile("MAX", root, slot, archive, profile, recovery);
} finally {
    java.util.Arrays.fill(profile, (byte) 0);
}
byte[] recovered = MobileBackup.restore("MAX", archiveRoot, slot, archive, recovery);
try {
    keys.importKey(slot, recovered);
} finally {
    java.util.Arrays.fill(recovered, (byte) 0);
    java.util.Arrays.fill(recovery, (byte) 0);
}
```

Используйте io.pingvela.sdk.MobileBackup и io.pingvela.secure.KeystoreMasterKey. Для WhatsApp укажите строку WhatsApp. root, archiveRoot и archive имеют тип File.

### iOS

```swift
import CryptoKit
import PingVela
import PingVelaDirect
import Foundation

let recovery = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
// Сохраните recovery отдельно до экспорта.
let keys = try KeychainMasterKey()
guard let profile = try keys.load(slot) else { throw PingVelaError("KEY_MISSING") }
try MobileBackup.exportProfile(provider: .max, root: root, slot: slot, archive: archive,
                               profileKey: profile, recoveryKey: recovery)
let recovered = try MobileBackup.restore(provider: .max, root: archiveRoot, slot: slot,
                                          archive: archive, recoveryKey: recovery)
try keys.importKey(slot, key: recovered)
```

Здесь root, archiveRoot и archive имеют тип URL. Для WhatsApp выберите .whatsapp. Используйте приватные каталоги вне системного резервного копирования.

## Восстановление

На другом устройстве нужны тот же UUID, сервис, файл и ключ восстановления. Используйте только часть примера начиная с restore. Существующий профиль или другой ключ с тем же UUID не заменяются. Откройте транспорт с archiveRoot и восстановленным ключом. Доступны просмотр, поиск и чтение сохранённых вложений без сети. Сеансы сервисов в архив не включаются. Для живого подключения создайте отдельный рабочий профиль. Объединение архивной и новой переписки не выполняется.

Архив PVMB1 состоит из аутентифицированных записей AES-256-GCM размером до 64 КиБ с отдельным ключом для каждого экспорта. Подмена, усечение и дописывание данных приводят к отказу. Файлы Node.js используют [отдельный формат](../runtime/BACKUP.md).

# Encrypted account history

`exportHistory(store, { source, account, key })` returns the encrypted archive as a Buffer. `restoreHistory(store, archive, { source, account, key })` restores it and returns the numbers of chats and messages. Both functions are synchronous and accept a TriCore store. Use the provider's source name and account ID. The account ID is the provider ID stored on chats, which may differ from the runtime slot UUID.

Keep a randomly generated 32-byte archive key in protected storage. Restore requires that key and the same provider account identity. Each export uses AES-256-GCM with a fresh nonce and authenticates the archive format version and contents. Save the returned bytes in a file accessible only to the intended user. Keep the key separately from the archive.

Create a fresh, writable destination store. Restore verifies authentication before writing and commits the import as one transaction. An archive includes visible chat headers, message text, attachment descriptions, and reactions for the selected account, including archived MAX chats. It excludes attachment files and provider credentials, sessions, grants, drafts, and queued operations. Every restored chat starts with sending permission disabled. Archives have a 128 MiB plaintext size limit and are processed in memory.

## Файловая копия с вложениями

Для больших архивов используйте exportHistoryFile и restoreHistoryFile из @pingvela/runtime. В копию SQLCipher входят видимые чаты одного аккаунта, сообщения, метаданные, реакции, черновики и загруженные вложения из media_cache. Сеансы, очередь, доступы, отдельные аватары и внешние файлы не экспортируются. Ограничения 128 МиБ для файлового API нет. Данные копируются по одной записи. Синхронный экспорт больших объёмов проводите в окно обслуживания.

```js
import { exportHistoryFile, restoreHistoryFile } from "@pingvela/runtime";
const options = { source: "MAX", account: providerAccountId, key: backupKey };
const saved = exportHistoryFile(runtime.get(slot).store, archivePath, options);
const read = restoreHistoryFile(runtime.get(emptySlot).store, archivePath, options);
```

Используйте отдельный случайный ключ 32 байта и идентификатор аккаунта провайдера из ключа чата. Восстанавливайте в пустой зашифрованный профиль того же сервиса до подключения аккаунта. Разрешение на отправку отключено для импортированных чатов. Импорт выполняется одной транзакцией. Существующий файл не заменяется. Требуется файловая система с поддержкой жёстких ссылок. Сохраняйте ключ отдельно от архива.

Для старого закрытого файла медиа или готовой резервной копии используйте protectFile(input, output, key). Это потоковое копирование блоками по 1 МиБ в отдельный зашифрованный файл. Исходник остаётся на месте. unprotectFile(input, output, key) явно создаёт новый открытый файл. Проверяйте восстановление в приватном каталоге. Для рабочей SQLite-базы с WAL используйте экспорт профиля, копирование одного файла работающей базы может потерять изменения. Утраченный ключ восстановить нельзя.

# PingVela Direct для Android API 26+

Положите pingvela-mobile-*.aar в app/libs. Архив включает Java SDK, KeystoreMasterKey и нативный модуль Go для arm64-v8a и x86_64. Дополнительный JAR PingVela не нужен. В app/build.gradle.kts подключите `implementation(files("libs/pingvela-mobile-1.0.0-rc.2.aar"))`. В манифесте укажите `android.permission.INTERNET`. Для Telegram через Go-мост дополнительно упакуйте TDLib в приложение.

```java
UUID slot = UUID.fromString(savedSlot);
byte[] key = new io.pingvela.secure.KeystoreMasterKey(context).loadOrCreate(slot);
GoBridgeTransport transport;
try {
    transport = GoBridgeTransport.open("MAX", context.getNoBackupFilesDir(), slot, key);
} finally {
    Arrays.fill(key, (byte) 0);
}
try {
    PingVela api = new PingVela(transport).account(slot);
    Models.AuthState state = api.auth(slot, PingVela.AuthOp.BEGIN, Collections.emptyMap());
    // Здесь выполняются опрос состояния входа и работа с чатами.
} finally {
    transport.close();
}
```

Для WhatsApp передайте строку `"WhatsApp"`. Для каждого профиля используйте свой постоянный UUID. При повторном открытии загрузите существующий ключ через `load(slot)`. Храните транспорт открытым, пока работаете с профилем. Сетевые операции и закрытие выполняйте вне главного потока.

Вызов listAccounts показывает профиль этого транспорта. Приложение само управляет списком профилей и их удалением. [Инструкция по входу и синхронизации](../../mobile/README.md) описывает обработку QR, работу с несколькими аккаунтами и ограничения.

## Telegram через Direct

Добавьте доверенную `libtdjson.so` и её зависимости для каждой целевой ABI в `app/src/main/jniLibs/<abi>/`. При упаковке включите извлечение нативных библиотек через `android { packaging { jniLibs { useLegacyPackaging = true } } }` в Gradle. Go-мост загружает библиотеку из файла на диске. Для сборок с R8 сохраните классы и методы `io.pingvela.bridge.**`, которые вызываются через reflection.

В примере выше замените вызов `GoBridgeTransport.open` следующим кодом.

```java
String tdlibPath = new File(context.getApplicationInfo().nativeLibraryDir, "libtdjson.so").getAbsolutePath();
transport = GoBridgeTransport.openTelegram(context.getNoBackupFilesDir(), slot, key,
        tdlibPath, apiId, apiHash);
```

Используйте собственные параметры Telegram API приложения. Метод принимает положительный `apiId` до 2147483647 и `apiHash` из 32 шестнадцатеричных символов. Исключите ключ профиля и параметры доступа из журналов. Путь к исполняемой библиотеке формируйте только из системного каталога нативных библиотек приложения. Сообщения, MCP, сетевые запросы и пользовательские файлы могут содержать недоверенные пути. Для существующего аккаунта сохраните его UUID, ключ и каталог.

## Потоковые вложения

Откройте профиль и передайте транспорт в `DirectTransfers`. Используйте поток чтения и точный размер для отправки, поток записи для скачивания. Выполняйте вызовы вне главного потока. После перезапуска сохраните частичный результат для проверки. При явной отмене удалите его. Если получен SEND_UNCONFIRMED, сначала проверьте историю. Формат операций и ограничения описаны в CORE.md в архиве SDK.

## Возобновление и архив Telegram Direct

После открытия профиля вызовите `DirectTransfers.transferList()`. Для `staging` используйте `resumeUpload` с исходным потоком с самого начала. Для `paused` или `ready` передайте в `resumeDownload` частичный файл RandomAccessFile, открытый в режиме rw. Отказ от задания выполняет `discard`. Не повторяйте автоматически отправку при `uncertain`.

В `MobileBackup` передайте строку `"Telegram"`. Восстановленный профиль открывается через `GoBridgeTransport.openRestoredTelegram` без авторизации. Сведения о составе копии в [BACKUP.md](BACKUP.md).

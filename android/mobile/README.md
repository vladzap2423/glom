# PingVela Direct для Android API 26+

Положите pingvela-mobile-*.aar в app/libs. Архив включает Java SDK, KeystoreMasterKey и нативный модуль Go для arm64-v8a и x86_64. Дополнительный JAR PingVela не нужен. В app/build.gradle.kts подключите `implementation(files("libs/pingvela-mobile-1.0.0-rc.2.aar"))`. В манифесте укажите `android.permission.INTERNET`. Для Telegram с локальным TDLib следуйте отдельной инструкции в android/README.md.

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

# PingVela для .NET 8

Библиотека для Windows-приложений обращается к HTTP-шлюзу PingVela. В ней есть типизированные запросы для управления аккаунтами, входа, списка чатов, поиска, отправки, реакций и передачи медиа. Для сборки нужен .NET 8 SDK. Внешних пакетов NuGet нет.

```csharp
using PingVela;

using var client = new PingVelaClient(
    "http://127.0.0.1:8787",
    Environment.GetEnvironmentVariable("PINGVELA_TOKEN")!);

foreach (var entry in await client.ListAsync())
{
    var account = client.Account(entry.Id);
    foreach (var chat in await account.ChatsAsync(new ChatOptions(Unread: true)))
        Console.WriteLine(chat.Title);
}
```

`CreateAsync` создаёт слот Telegram, WhatsApp или MAX. `Account(id)` возвращает клиент этого слота. `AuthAsync` поддерживает начало входа, передачу полей, опрос состояния и сброс сессии. `Default` использует маршруты шлюза без идентификатора слота, в том числе в деморежиме.

`AvatarAsync` и `DownloadAsync` возвращают объект MediaResult со строкой Base64. Для `UploadAsync` передайте имя и строку Base64, например из `Convert.ToBase64String(bytes)`. Максимальный размер исходного файла для загрузки составляет 24 МиБ.

Каждый запрос принимает `CancellationToken`. Стандартный тайм-аут составляет 30 секунд. `PingVelaException` содержит код ошибки и HTTP-статус, если шлюз вернул ответ. По умолчанию разрешены HTTPS и HTTP на loopback-адресе. Стандартный HTTP-обработчик не следует перенаправлениям и не хранит cookies.

## Сборка и тесты

Выполните из корня репозитория.

```powershell
dotnet run --project windows/PingVela.Tests/PingVela.Tests.csproj
dotnet pack windows/PingVela/PingVela.csproj --configuration Release
```

Первый вызов запускает офлайн-тесты через подставной `HttpMessageHandler`. Второй создаёт пакет NuGet в `windows/PingVela/bin/Release`. Для подключения исходного проекта используйте ссылку на `windows/PingVela/PingVela.csproj`.

## Новые сообщения и вложения

`await account.ChangesAsync(cursor, 15000, cancellationToken)` ожидает изменения до 15 секунд. Начните с null, затем передавайте полученный Cursor. При Changed=true обновите список и открытый диалог. Загрузка истории не отмечает сообщения прочитанными. Вызовите MarkReadAsync с последним показанным Id и remote=true для подтверждения в мессенджере.

`(await account.DownloadAsync(key, id, index)).GetBytes()` возвращает байты фото или аудио. В Attachment.MimeType приходит тип содержимого, если он известен. Отправка записи моно Ogg Opus длительностью 5 секунд выполняется через `await account.UploadAsync(new UploadMessage(key, "voice.ogg", Convert.ToBase64String(bytes), Kind: "voice", Duration: 5))`. Для фото укажите photo, для музыки — audio.

## Окно входа Windows x64

Для сборки из репозитория подготовьте выпуски NuGet и runtime 1.0.0-rc.2 в releases. В PowerShell из каталога windows запустите `./prepare-demo.ps1`, затем `./Start.cmd`. Нужны SDK .NET 8, Node.js x64 22.13+ с npm и Python 3.12 x64 с py launcher. Готовый комплект PingVela-Windows-Android.zip уже содержит App, packages и wheels. В нём начните со Start.cmd. Отправка сообщений в примере отключена.

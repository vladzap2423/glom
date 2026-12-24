# PingVela SDK · инструкция для агента-разработчика

Используй этот комплект для интеграции PingVela в приложение владельца на Windows x64, Android и macOS. Сначала изучи существующий проект и требования владельца. Сохрани его архитектуру и дизайн. Создай интерфейс приложения в его проекте. Здесь поставляются библиотеки без готового приложения. Все пути ниже отсчитываются от каталога с этим файлом.

## Состав и ограничения

| Платформа | Библиотеки | Вход |
| --- | --- | --- |
| Windows 10/11 x64, Direct | .NET 8 и локальный процесс Go | MAX и WhatsApp по номеру или QR. Нужна проверка на Windows |
| Windows x64, шлюз | .NET 8 и локальный процесс Node.js, версия 1.0.0-rc.2 | QR для MAX и WhatsApp, пароль MAX при запросе. Telegram требует собственные api_id и api_hash |
| macOS 13+, arm64 и x86_64 | Локальный Swift Package с бинарным ядром Go | MAX и WhatsApp по QR или по номеру |
| Android 8+, API 26 | AAR Lab 7, arm64-v8a и x86_64 | MAX и WhatsApp по QR или по номеру. Telegram с TDLib в комплект не входит |

Windows Direct, Android и macOS используют одно ядро Go. Windows со шлюзом использует адаптеры Node.js и Python. Для входа и синхронизации нужен интернет, отдельный облачный сервер PingVela не требуется. Профили на разных устройствах независимы. Сторонние сервисы могут менять неофициальные протоколы.

## Восстановление WhatsApp Direct

При открытии существующего профиля WhatsApp используй `begin` с полем `method=restore`. Результат `offline` разрешает чтение локальной истории во время фонового подключения. Проверяй статус при изменениях и периодически, разрешай отправку только после подключения. Не запускай второй цикл автоматических повторов. Состояние `phone` означает отсутствие сохранённой привязки. Запрашивай новую привязку только по действию пользователя.

## Имена и источник чата

В Direct показывай `chat.title` вместе со значком `chat.source` и подписью профиля из `account`. Для отправки и хранения связей используй неизменный `key`. WhatsApp сопоставляет LID с контактами этого профиля. Если имя отсутствует, отображается известный номер либо «Без имени». Цифры LID не являются телефонным номером.

Для собственного названия в зашифрованной истории Direct вызови `setLocalName` с полями `key` и `name` (до 80 символов). Пустая строка возвращает имя сервиса. На Mac используется `try await api.setLocalName(key: chat.key, name: name)`. После успешного ответа обнови список чатов. Поле `nickname` содержит назначенное пользователем имя. На сервер мессенджера оно не отправляется.

## Windows Direct

Для MAX и WhatsApp на Windows 10/11 x64 добавь ссылку на `Windows/Direct/PingVela.Direct.dll` в проект .NET 8 и помести DLL вместе с `Windows/Direct/pingvela-direct.exe` в защищённый каталог установки. Используй абсолютные пути к EXE и приватному каталогу данных. Direct запускает один дочерний процесс Go на профиль и связывается с ним через перенаправленные каналы ввода и вывода. Храни постоянный GUID и случайный 32-байтовый ключ в защищённом хранилище Windows. При открытии сохранённого профиля используй исходный ключ.

```csharp
using PingVela;
using PingVela.Direct;
using System.Security.Cryptography;

DirectClient client;
try
{
    client = await DirectClient.OpenAsync(
        Path.Combine(AppContext.BaseDirectory, "pingvela-direct.exe"),
        Source.MAX, accountDirectory, slot, key);
}
finally
{
    CryptographicOperations.ZeroMemory(key);
}
await using var account = client;
var state = await account.AuthAsync(AuthOp.Begin,
    new Dictionary<string, string> { ["method"] = "qr" });
```

При показе QR вызывай `AuthAsync(AuthOp.Poll)` каждые 1–2 секунды, пока пользователь ждёт подтверждения. После `ready` загрузи `ChatsAsync()`. Проверяй `CapabilitiesAsync` перед операциями. Для входа по номеру замени словарь первого вызова на `new Dictionary<string, string> { ["method"] = "phone", ["phone"] = phoneE164 }`. Для WhatsApp используй `Source.WhatsApp`. Обрабатывай состояния по таблице Android ниже. Используй `state.PairingCode` для WhatsApp и `state.VerificationUrl` для ручной проверки MAX. После проверки вызови `account.AuthAsync(AuthOp.Answer, new Dictionary<string, string> { ["captchaToken"] = proof })`. Для следующих шагов подставляй `code` и `password` по очереди только при запросе сервиса. Не записывай секреты или ответы авторизации в журнал. Перед повторным открытием того же профиля дождись завершения `DisposeAsync()`.

DLL Direct содержит собственные типы из пространства имён `PingVela`. Выбери Direct или NuGet-клиент шлюза для одного проекта. При необходимости используй разные проекты или псевдонимы сборок. Windows Direct собран для x64. Проверь запуск и вход на Windows перед поставкой. Сведения о зависимостях находятся в `Windows/Direct/NOTICES.txt`.

## Windows со шлюзом Node.js

1. Установи .NET 8 SDK и Node.js x64 версии 22.13+ с npm. Добавь каталог Windows/packages как локальный источник NuGet. Подключи пакет PingVela версии 1.0.0-rc.2. Из каталога комплекта для нового проекта можно выполнить следующие команды PowerShell, подставив путь к проекту. Сохрани источник NuGet в конфигурации проекта для повторных сборок.

```powershell
dotnet add .\MyApp\MyApp.csproj package PingVela --version 1.0.0-rc.2 --source .\Windows\packages
Push-Location Windows
npm.cmd ci --ignore-scripts --no-audit --no-fund
node node_modules/@pingvela/runtime/vendor/verify.cjs
Pop-Location
```

2. Для MAX нужен Python 3.12 x64 с py launcher. Из корня комплекта выполни команды ниже. Передай абсолютный путь к созданному Python через переменную окружения дочернего процесса PINGVELA_PYTHON.

```powershell
py -3.12 -m venv Windows\.max-env
.\Windows\.max-env\Scripts\python.exe -m pip install --only-binary=:all: --require-hashes -r Windows\max-requirements.lock
$env:PINGVELA_PYTHON = (Resolve-Path Windows\.max-env\Scripts\python.exe).Path
```

3. Клиент .NET работает через локальный HTTP-шлюз. Для запуска ядра создай Windows/host.mjs рядом с package.json по образцу ниже. Включи этот файл и установленные для Windows зависимости в план поставки своего приложения. Сам пакет @pingvela/runtime содержит исполняемые модули JavaScript и Python. Не публикуй шлюз во внешнюю сеть.

```js
import { once } from "node:events";
import { createInterface } from "node:readline";
import { createAccountGateway, openRuntime } from "@pingvela/runtime";

const lines = createInterface({input: process.stdin});
const [config] = await once(lines, "line");
const {dir, key, token} = JSON.parse(config);
if (!dir || !/^[0-9a-f]{64}$/i.test(key) || !/^[0-9a-f]{64}$/i.test(token) || token === key)
  throw Error("Invalid configuration");
const stopped = new Promise(resolve => {
  lines.once("close", resolve);
  if (process.stdin.readableEnded) resolve();
});
const runtime = await openRuntime({dir, masterKey:Buffer.from(key,"hex"), pythonPath:process.env.PINGVELA_PYTHON});
const server = createAccountGateway(runtime, {token, allowSend:false});
try {
  server.listen(0, "127.0.0.1");
  await once(server,"listening");
  console.log(server.address().port);
  await stopped;
} finally {
  await new Promise(resolve => server.close(resolve));
  await runtime.close();
}
```

4. Запусти node с абсолютным путём к host.mjs через ProcessStartInfo. Задай UseShellExecute=false, RedirectStandardInput=true, RedirectStandardOutput=true и StandardInputEncoding=new UTF8Encoding(false). Передай через stdin одну строку JSON с полями dir, key и token. Используй абсолютный путь к постоянной приватной папке приложения, постоянный случайный ключ из 32 байт и независимый случайный токен из 32 байт для каждого запуска. Для обоих секретов используй Convert.ToHexString. Запиши строку через WriteLineAsync, выполни FlushAsync и держи stdin открытым до завершения приложения. Прочитай первую строку stdout с тайм-аутом, проверь порт от 1 до 65535. При завершении освободи клиент, закрой stdin и дождись выхода процесса.

Для хранения ключа под Windows используй PingVela.DpapiMasterKey с постоянным GUID хранилища и отдельной приватной папкой для ключа. LoadOrCreate вызывай при создании хранилища. Для существующей базы используй Load. Если ключ потерян, останови открытие и сохрани исходные данные. Не передавай секреты через аргументы командной строки.

5. Минимальная последовательность для нового профиля по кнопке пользователя показана ниже. Для существующего профиля используй ListAsync и выбранный Id. Не создавай новый профиль на каждом запуске.

```csharp
using PingVela;

using var api = new PingVelaClient($"http://127.0.0.1:{port}", token);
var profile = await api.CreateAsync(Source.WhatsApp); // либо Source.MAX
var account = api.Account(profile.Id);
var state = await account.AuthAsync(AuthOp.Begin);
```

Держи api открытым во время работы. Отображай state.Qr как PNG из data URL, замени при обновлении. Пока Wait=true или есть QR, вызывай AuthAsync(AuthOp.Poll) каждые 1–2 секунды, пока виден экран. При Fields запроси указанные поля и передай через AuthAsync(AuthOp.Answer, fields). Ключ словаря равен Id поля. Для MAX это password. Для Telegram также передавай step, если он выдан. При Error останови автоматические повторы и предложи повторить вручную. После Step == "ready" загрузи ChatsAsync(). Закрытие окна не должно вызывать Forget или RemoveAsync.

В образце шлюза отправка отключена. Если приложение должно отправлять сообщения, настрой allowSend по разрешениям пользователя. Для отложенной отправки отдельно настрой allowQueuedSend в openRuntime. Не включай отправку при проверке входа.

## Android

Скопируй Android/pingvela-mobile-lab.aar в app/libs. В app/build.gradle.kts добавь в dependencies строку `implementation(files("libs/pingvela-mobile-lab.aar"))`. Укажи minSdk 26 или выше и android.permission.INTERNET в AndroidManifest.xml. Дополнительный JAR не нужен. Выбор фото и запись голоса реализует приложение. Запрашивай разрешение на микрофон при начале записи.

Для каждого профиля сохрани UUID и сервис. Вызовы SDK выполняй вне главного потока. Пример открытия на Java использует context, slot типа UUID и флаг isNew.

```java
import io.pingvela.sdk.*;
import io.pingvela.secure.KeystoreMasterKey;
import java.util.*;

KeystoreMasterKey keys = new KeystoreMasterKey(context);
byte[] key = isNew ? keys.loadOrCreate(slot) : keys.load(slot);
if (key == null) throw new IllegalStateException("Profile key unavailable");
GoBridgeTransport transport;
try {
    transport = GoBridgeTransport.open("MAX", context.getNoBackupFilesDir(), slot, key);
} finally {
    Arrays.fill(key, (byte) 0);
}
PingVela api = new PingVela(transport).account(slot);
Models.AuthState state = api.auth(slot, PingVela.AuthOp.BEGIN,
    Collections.singletonMap("method", "phone"));
```

Для WhatsApp передай строку "WhatsApp". На каждый открытый профиль создай отдельный транспорт. Закрывай transport.close() вне главного потока после завершения активных вызовов. Не сбрасывай попытку входа при переключении приложений.

| Состояние | Действие |
| --- | --- |
| phone | После нажатия кнопки вызови BEGIN с method=phone и phone в международном формате. Для QR вызови BEGIN с method=qr |
| max-verify | Покажи verificationUrl в изолированном виджете VK ID. После ручной проверки однократно передай ANSWER с captchaToken |
| max-code | Передай ANSWER с полем code как строкой, сохрани ведущие нули |
| max-password | Передай ANSWER с полем password |
| wa-link | Покажи pairingCode. Пользователь вводит его в официальном WhatsApp на основном телефоне. Обновляй при смене кода |
| qr или заполненное поле qr | Покажи PNG из data URL. Пользователь сканирует QR с авторизованного устройства |
| connecting или wait=true | Вызывай POLL с пустым словарём примерно раз в секунду, пока пользователь ожидает подтверждения |
| ready | Открой чаты и начни синхронизацию |

Если заполнено error, останови опрос и покажи note или локальное сообщение. Для отмены незавершённого входа вызови BEGIN с method=cancel. Не отправляй код повторно автоматически.

Для max-verify разрешай только HTTPS, хост id.vk.ru или id.vk.com и путь /not_robot_captcha без учётных данных, порта и фрагмента. Проверяй единственный domain=web.max.ru и единственный непустой session_token. Сервис может запрещать показ в iframe. Сохраняй ограничения страницы и её фактический источник. После результата или отмены уничтожь WebView. Не сохраняй ссылку и токен. Оставь пользователю возможность выбрать QR.

## macOS

На шаге max-verify открой страницу как основной документ отдельного WKWebView с непостоянным хранилищем. Сохрани параметры временной ссылки. Для origin используй фактический HTTPS-источник страницы. Запрещай переходы на посторонние адреса. Принимай событие message только от основного окна этой проверки с совпадающими event.origin и event.source. Для результата проверяй type=vk-sak-sdk, handler=VKCaptchaGetResult и непустой params.token. Передавай результат ровно один раз для текущей попытки. Повтор загрузки страницы не должен запрашивать новый код.

Добавь `macOS/PingVelaMacSDK` в Xcode как локальный Swift Package. Подключи продукты `PingVela` и `PingVelaDirect`. Бинарный XCFramework содержит arm64 и x86_64. Используй macOS 13 или новее. Для каждого профиля сохрани UUID и сервис. Создавай каталог данных в приватной области приложения. Храни ключ через `KeychainMasterKey`. Для существующего профиля останови открытие при отсутствии ключа. Открывай и закрывай транспорт вне главного потока.

```swift
import Foundation
import PingVela
import PingVelaDirect

func openProfile(directory: URL, slot: UUID, isNew: Bool) throws -> GoBridgeTransport {
    let keys = try KeychainMasterKey()
    let key: Data
    if isNew {
        key = try keys.loadOrCreate(slot)
    } else {
        guard let existing = try keys.load(slot) else { throw PingVelaError("KEY_MISSING") }
        key = existing
    }
    return try GoBridgeTransport.openMobile(provider: .max, directory: directory, slot: slot, key: key)
}

func showQR(_ transport: GoBridgeTransport) async throws -> AuthState {
    try await PingVela(transport: transport).auth(
        account: transport.slot, op: .begin, fields: ["method": "qr"])
}
```

Для WhatsApp выбери `.whatsapp`. Для входа по номеру используй таблицу состояний Android с `.begin`, `.poll` и `.answer`. При отображении QR проверяй его обновление через `.poll`. Для работы с чатами используй `PingVela(transport: transport).scoped(to: transport.slot)`. При выходе дождись активных операций и вызови `transport.close()`. Для записи голоса передавай `VoiceCodec.encode` моно PCM16LE 48 кГц, а для воспроизведения используй WAV из `VoiceCodec.decode`.

На Apple Silicon проверены локальная форма входа, Keychain и получение свежего QR для MAX и WhatsApp. Реальный вход, доступ к истории и запуск на Intel Mac требуют проверки. Дополнительные сведения о хранении ключей приведены в `macOS/PingVelaMacSDK/KEYS.md`.

## Общая логика и приёмка

| Задача | Windows, клиент профиля | Android |
| --- | --- | --- |
| Список чатов и сообщения | ChatsAsync, MessagesAsync | chats, messages |
| Изменения и поиск | ChangesAsync, SearchAsync | changes, search |
| Отправка и прочтение | SendAsync, MarkReadAsync | send, markRead |
| Аватар и вложения | AvatarAsync, DownloadAsync, UploadAsync | avatar, download, upload |
| Доступные действия | CapabilitiesAsync | capabilities |

При запуске открой по одному экземпляру Direct для каждого сохранённого профиля MAX и держи его подключённым, пока приложение работает. После соединения ядро подгружает свежие сообщения максимум десяти чатов каждого профиля, начиная с непрочитанных. Входящие события поступают по всем чатам, даже когда они не открыты. Подпишись на `changes` каждого профиля. Фоновая загрузка не должна вызывать `markRead`.

В Direct для MAX вызывай `messages` без `before` при открытии чата. Покажи локальные сообщения сразу и обнови их по событию `changes`. Для продолжения при прокрутке вверх передавай `before` из поля `cursor` самого старого показанного сообщения и `take=50`. Запрашивай одну страницу за раз, сохраняй позицию чтения и исключай повторы по ID. Не перебирай историю всех чатов в фоне. Поиск работает по уже загруженным сообщениям.

Храни курсор изменений отдельно для каждого профиля. При обновлении загружай список чатов и открытый диалог. Отмечай прочитанными только показанные сообщения. При сетевом тайм-ауте сначала проверь историю, чтобы избежать дублей. Не записывай в журналы QR, пароли, коды, секреты, ссылки проверки и содержимое переписки.

Проверь сборку на целевых платформах, создание двух профилей одного сервиса, отсутствие смешивания данных, QR, ручное подтверждение входа, повторное открытие, фон, потерю сети и загрузку чатов. Реальный вход выполняет владелец устройства. Проверку отправки выполняй только в согласованном тестовом чате. Отдельно укажи, какие проверки прошли на устройстве, а какие остались неподтверждёнными.

## Обновление Direct для PingVela 0.9.16

Восстанавливай все сохранённые профили при запуске, сохраняя выбор пользователя. Запускай фоновые запросы отдельно для каждого профиля. Для MAX передавай пустой номер в режиме phone при восстановлении сохранённого сеанса. Параметр `localOnly: true` у MAX `messages` исключает сетевую загрузку. Даже при короткой первой странице оставляй возможность запросить более раннюю историю. Обновление списка чатов не должно отменять загрузку страницы.

- Для поиска в MAX и WhatsApp вызови `lookupContact` с полем `phone` в международном формате. После подтверждения вызови `addContact` с тем же номером, `contactId` из результата и необязательным `name` до 80 символов. Проверяй `ok` и `error`. Открой диалог по возвращённому `key`. MAX добавляет контакт в сервис, WhatsApp сохраняет имя локально в профиле. Системная адресная книга остаётся без изменений. Отправку выполняй отдельным действием.
- Если более ранних сообщений WhatsApp локально нет, по действию пользователя вызови `requestHistory` с полями `key` и `lastId` самого старого сообщения. Успех означает отправку запроса на основной телефон. После `changes` перечитай страницу с тем же курсором. Ответ и глубина истории зависят от телефона. При `cooldown` подожди 30 секунд.
- Поле сообщения `delivery` необязательно. Значение `accepted` означает приём сервисом. WhatsApp также передаёт `delivered` и `read`. В группах `delivered_some` и `read_some` относятся к части участников. При отсутствии подтверждения оставляй статус неизвестным. Для Windows Direct используй `CallAsync<JsonElement>` из System.Text.Json для новых операций и дополнительных полей JSON, на Android используй вызовы AAR по имени операции.
- На Mac подключай Telegram через отдельный продукт `PingVelaTelegram`. Инструкция и ограничения находятся в `macOS/PingVelaMacSDK/Telegram/README.md`. Встроенные библиотеки Telegram требуют Apple Silicon с macOS 27 или новее. Реквизиты приложения задаёт владелец. Файлы TDLib могут сохраняться в открытом виде. Не применяй к Telegram операции Direct для контактов или резервных копий.

Для быстрого открытия предыдущей страницы MAX сначала запроси сообщения с тем же курсором и localOnly=true. Затем проверь страницу с сервера обычным запросом с исходным курсором. Совмещай записи по идентификатору внутри профиля и чата. Сохраняй координату видимого сообщения при вставке. Для общей ленты используй пару из UUID профиля и ключа чата. У каждого профиля должен быть свой транспорт для отправки и отметок прочтения.

Версия 0.9.16 поддерживает голосовые WhatsApp с ненулевой начальной позицией и одной полной страницей аудио Ogg без признака конца потока. Для вложений WhatsApp с transient=true не сохраняй расшифровку на диск. В приложении Mac автоматическая расшифровка реализована локально средствами Speech. На других платформах подключай собственное распознавание отдельно. Само чтение аудио для распознавания не должно вызывать markRead.

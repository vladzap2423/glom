# PingVela

В этом репозитории находятся приложения для Windows и macOS, тестовые приложения для iPhone и Android, общий SDK и MCP. Версия настольных клиентов — 0.9.38, SDK — 1.0.0-rc.2.

## Начало работы на другом компьютере

Клонируйте приватный репозиторий под своей учётной записью GitHub. Все команды для платформ ниже выполняются из корня проекта.

```sh
git clone https://github.com/vladzap2423/pingvela.git
cd pingvela
```

### Windows x64

Для разработки установите Git и Node.js 24 x64 с npm. В PowerShell выполните

```powershell
cd windows/Desktop
npm.cmd ci
npm.cmd test
npm.cmd start
```

Обычный запуск открывает интерфейс. Для проверки с тестовыми чатами закройте приложение через трей и выполните `npm.cmd run test:ui`. Для подключения настоящих сервисов установите PingVela 0.9.27 x64 из отдельного архива и запустите `npm.cmd run start:installed`. Команда проверяет файлы установленной версии и использует отдельный профиль разработки. Потребуется новый вход. [Запуск, компоненты и упаковка](windows/Desktop/README.md).

### Mac и iPhone

Понадобятся Xcode, Node.js 24, Go версии из [mobile/go.mod](mobile/go.mod) и инструменты Go Mobile. Для настольной сборки с Telegram нужен Homebrew на совместимом Apple Silicon Mac. Один раз подготовьте инструменты, затем выбирайте нужную платформу.

```sh
(cd mobile && go install golang.org/x/mobile/cmd/gomobile golang.org/x/mobile/cmd/gobind)
export PATH="$(go env GOPATH)/bin:$PATH"
```

Для [приложения macOS](macapp/README.md) выполните

```sh
mobile/build-macos.sh
macapp/build.sh
(cd macapp && swift test)
```

Для [PingVela Lab на iPhone](examples/README.md) выполните

```sh
mobile/build-apple.sh
PV_IOS_VERSION=lab mobile/package-apple.sh
examples/ios-app/prepare.sh
open examples/ios-app/PingVelaLab.xcodeproj
```

Выберите схему PingVelaLab и симулятор. Для устройства добавьте команду разработчика в локальный `examples/ios-app/Local.xcconfig`, если скрипт не обнаружил её автоматически. При обновлении iOS SDK замените сгенерированный каталог `examples/ios-app/SDK` свежей распаковкой через `prepare.sh`. Файл подписи храните отдельно.

### Синхронизация исходников

Перед сменой компьютера отправьте свои коммиты в GitHub. На втором компьютере при чистом рабочем дереве выполните `git pull --ff-only`. История сообщений, аккаунты, пароли, подписи, настройки MCP, зависимости и готовые сборки остаются на каждом устройстве. После изменения библиотек пересоберите соответствующий SDK. Закреплённые версии зависимостей и проверяемые исходники в `vendor/` входят в Git.

## PingVela SDK 1.0.0-rc.2

Кандидат в релиз. [Прямое подключение MAX и WhatsApp](mobile/README.md). [Изменения, подключение, ограничения и проверки](SDK-BETA.md).

Библиотека для приложений с несколькими аккаунтами Telegram, WhatsApp и MAX. Один профиль соответствует одному подключению. Каждый профиль имеет свой UUID, базу истории и ключи для сессий. Клиент хранит UUID вместе с ключом чата.

| Платформа | Подключение | Возможности без отдельного сервера |
| --- | --- | --- |
| [Android и JVM](android/README.md) | AAR для Android, JAR для JVM | Android API 26+ поддерживает MAX и WhatsApp напрямую, Telegram с JNI и TDLib |
| [iOS 15+ и macOS 12+](apple/README.md) | Swift Package | iOS поддерживает MAX и WhatsApp напрямую, Telegram с TDLib |
| [macOS 13+ Direct](mobile/README-macos.md) | Swift Package и XCFramework | MAX и WhatsApp на общем ядре Go, [приложение для macOS 14+](macapp/README.md) |
| [Windows x64 Direct](windows/Direct/README.md) | .NET 8 и локальный процесс Go | MAX и WhatsApp на том же ядре, нужен тест на Windows |
| [Windows](windows/README.md) | NuGet для .NET 8 | Локальный процесс PingVela на том же компьютере |
| [Node.js](runtime/README.md) | @pingvela/runtime | Все три адаптера, для MAX нужен Python |
| [TypeScript и JavaScript](sdk/README.md) | @pingvela/sdk | Встраиваемый транспорт или HTTP |
| [MCP](deploy/README.md) | Streamable HTTP | Отдельный сервер с разрешениями по чатам |

Мобильные приложения для MAX и WhatsApp используют [Android AAR](android/mobile/README.md) или [iOS Swift Package](apple/mobile/README.md). Подключения выполняются с телефона, собственный сервер не требуется. Все три сервиса доступны через один HTTP API. В локальном режиме Telegram подключается к сети мессенджера с устройства. Сборка приложения должна включать TDLib. Для проверки на телефоне используйте [PingVela Lab для Android и iOS](examples/README.md).

## Защита данных

[Мобильный кеш и резервные копии](mobile/BACKUP.md) · [Резервные копии Node.js и защита старых файлов](runtime/BACKUP.md) · [Переход с открытых баз](runtime/ENCRYPTION.md)

## Сообщения и синхронизация

SDK возвращает имена отправителей, аватары и вложения. Для фотографий, музыки и голосовых предусмотрены отдельные типы отправки. Голосовые требуют моно Ogg Opus и длительность в секундах. MAX передаёт обычную музыку как файл. Запись звука, показ фото и воспроизведение выполняет приложение. [Пример для браузера](examples/media.mjs) показывает, как получить медиа и подтвердить чтение после показа сообщения.

Метод changes доступен через шлюз и в локальных адаптерах Telegram, WhatsApp и MAX. Клиент ждёт изменения до 20 секунд и получает ответ раньше при появлении данных. Шлюз проверяет изменения активных баз каждые 125 мс. Это интервал наблюдения за SQLite, время доставки из мессенджера зависит от сети и адаптера. Для уведомлений приложения подключите [наблюдатель APNs или FCM](runtime/PUSH.md).

## Проверка без аккаунтов

Установите Node.js 22.13+ и npm. Из корня репозитория выполните

```sh
npm ci --ignore-scripts
npm run verify:all
npm run demo
npm run pack:sdk
```

Демо читает вымышленные сообщения из временной базы и удаляет её после завершения. В releases появятся два независимых npm-архива. Для клиентского проекта установите `npm install /путь/к/pingvela-sdk-1.0.0-rc.2.tgz`. Для встроенного ядра достаточно `npm install /путь/к/pingvela-runtime-1.0.0-rc.2.tgz`.

## Встроенное ядро на компьютере

```js
import { openRuntime, PingVelaAccounts, accountTransport } from "@pingvela/runtime";

const host = await openRuntime({
  dir: process.env.PINGVELA_HOME,
  masterKey: Buffer.from(process.env.PINGVELA_MASTER_KEY, "hex"),
  pythonPath: process.env.PINGVELA_PYTHON,
});
try {
  const api = new PingVelaAccounts(accountTransport(host));
  const saved = await api.list();
  const telegram = saved.find(x => x.source === "Telegram") ?? await api.create("Telegram");
  const account = api.account(telegram.id);
  const state = await account.auth("begin");
  // Покажите поля state.fields в приложении и продолжите вход.
} finally {
  await host.close();
}
```

Оставляйте host открытым на всё время работы приложения. Передайте `{ allowSend: true }` вторым аргументом accountTransport для отправки сообщений, файлов, реакций и отметок прочтения. Не открывайте одну директорию одновременно в двух процессах. Для MAX укажите абсолютный путь к Python 3.12 с установленными зависимостями из max-platforms.lock.

## API владельца и MCP

Для подключения к уже открытым на Mac аккаунтам используйте [локальный MCP PingVela и бота для важных сообщений](mcp/MAC.md). Облачный сервер работает с собственными сессиями.

Для первой установки на компьютере выполните `npm run setup`, затем `npm run host`. Команда setup записывает в .env.pingvela три случайных ключа и создаёт пустой список разрешений MCP. Сохраните ключи в защищённом месте. Основной API слушает 127.0.0.1:8787, MCP — 127.0.0.1:8788/mcp. Настройка HTTPS и Docker описана в [руководстве по развёртыванию](deploy/README.md).

- PINGVELA_MASTER_KEY защищает реестр, историю сообщений и данные входа Runtime. [Обновление и формат хранения](runtime/ENCRYPTION.md). Используйте шифрование диска и резервных копий.
- PINGVELA_TOKEN даёт владельцу полный доступ к профилям и их удалению. PINGVELA_WRITE=1 отдельно разрешает запись в чаты.
- PINGVELA_MCP_TOKEN открывает агенту только разрешённые чаты. По умолчанию список пуст и отправка выключена.
- PINGVELA_HOME указывает на каталог профилей. Для локального запуска setup задаёт ./data. В контейнере используется отдельный том.
- PINGVELA_PYTHON задаёт интерпретатор для MAX. В репозитории по умолчанию используется .max-env.

Для Python 3.12 в macOS или Linux выполните

```sh
python3.12 -m venv .max-env
.max-env/bin/python -m pip install --require-hashes -r max-platforms.lock
.max-env/bin/python -m unittest discover -s tricore/test
```

Для Windows PowerShell

```powershell
py -3.12 -m venv .max-env
.\.max-env\Scripts\python.exe -m pip install --require-hashes -r max-platforms.lock
.\.max-env\Scripts\python.exe -m unittest discover -s tricore/test
```

## Вход и работа с чатами

Используйте [пример SDK](sdk/README.md). При вызове HTTP напрямую отправляйте POST с `Authorization: Bearer <PINGVELA_TOKEN>` и `Content-Type: application/json`. Результат обёрнут в `{"data": ...}`, ошибка — в `{"error":"CODE"}`. Максимальный размер обычного запроса 64 КиБ, файла до кодирования — 24 МиБ.

| Путь | Назначение |
| --- | --- |
| /v1/accounts/list | Список сохранённых профилей |
| /v1/accounts/create | Новый профиль с полем source |
| /v1/accounts/{uuid}/auth | Вход, опрос состояния, очистка сессии |
| /v1/accounts/{uuid}/remove | Безвозвратное удаление локального профиля |
| /v1/accounts/{uuid}/{operation} | chats, messages, search, status, send, markRead, react, avatar, download, upload, changes |

В Telegram укажите собственные apiId и apiHash из my.telegram.org. Затем передавайте value для очередного запроса телефона, кода или пароля. Для WhatsApp и MAX интерфейс отображает QR, MAX может запросить password. Ориентируйтесь на поля очередного ответа. Не сохраняйте QR, коды и пароли в журнале. Для второго аккаунта вызовите create с тем же source. Схемы входных параметров и ответов находятся в [Operations](sdk/index.ts).

На сервере forget очищает историю и данные входа слота, remove удаляет ещё и UUID. Эти операции не удаляют сам аккаунт в мессенджере. В нативном режиме Telegram forget вызывает выход из сессии TDLib. Не повторяйте отправку автоматически после тайм-аута.

## Проверки и зависимости

Скрипт `node scripts/interop.mjs android apple windows` проверяет клиентов Java, Swift и .NET через один временный HTTP API. Нужны собранный SDK, JDK 21, Swift и .NET 8. Допускается перечислить только нужные платформы. Внешние аккаунты не используются. `npm run gateway` оставлен для старого однопрофильного API чтения на порту 8787, отдельно от host.

Код PingVela использует [исходное ядро TriCore](tricore/README.md), TDLib, Baileys, PyMax, whatsmeow, SQLCipher и SDK протокола MCP. Информация о сторонних компонентах и лицензиях находится в [vendor](vendor/README.md). MAX и WhatsApp используют неофициальные клиенты. Совместимость с живыми сервисами проверяйте на тестовых аккаунтах перед выпуском.

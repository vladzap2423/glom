# @pingvela/sdk

Клиент PingVela для JavaScript и TypeScript. Пакет ESM без зависимостей. HTTP-транспорт использует fetch, URL и AbortController. В приложении можно передать собственный Transport, например для IPC.

```ts
import { PingVela, httpTransport } from "@pingvela/sdk";

export async function inbox(baseUrl: string, token: string) {
  const client = new PingVela(httpTransport({ baseUrl, token }));
  const [chat] = await client.chats({ unread: true });
  if (!chat) return [];
  return client.messages(chat.key, { take: 30 });
}
```

Укажите адрес шлюза без /v1. Для удалённого сервера нужен HTTPS. Токен открывает всю историю одного профиля. Получайте его из защищённого хранилища устройства. Не включайте его в сборку. В браузере используйте один origin с API.

- `chats({ source, unread, query, take, offset })` возвращает чаты в порядке последней активности. Сохраняйте непрозрачный ключ `key`.
- `messages(key, { before, query, take })` возвращает сообщения от новых к старым. Для следующей страницы передайте `cursor` последнего сообщения в `before`.
- `search(query, { take })` ищет текст в локальной истории профиля.
- `status()` возвращает последние сохранённые статусы источников.
- `send({ key, text, reply })` принимает до 4000 символов. Необязательный reply содержит ID сообщения из этого же чата. Нужен шлюз с включённой отправкой и активным адаптером. Ответ note не гарантирует доставку.

Параметры выборки необязательны, take от 1 до 250. Время указано в миллисекундах Unix. При ошибке HTTP-транспорт выбрасывает PingVelaError с полями code и status. При сетевой ошибке status равен 0. Тайм-аут по умолчанию 30 секунд. После тайм-аута результат отправки неизвестен, проверьте историю перед повтором.

## Несколько аккаунтов

```ts
import { PingVelaAccounts, httpTransport } from "@pingvela/sdk";

const profiles = new PingVelaAccounts(httpTransport({ baseUrl, token }));
const saved = await profiles.list();
// Только при явном добавлении нового профиля
const slot = await profiles.create("Telegram");
const client = profiles.account(slot.id);
const state = await client.auth("begin");
```

create поддерживает Telegram, WhatsApp и MAX. Сохраните UUID слота. Повторный create всегда добавляет новый профиль. Передавайте поля, указанные в state.fields, в `auth("answer", fields)`. Передайте также step, если он выдан. Для проверки статуса используйте `auth("poll")`. Успешный вход возвращает step=ready. Пока wait=true, делайте паузу между опросами. Если canQr=true, можно передать `{ method: "qr" }`. Шлюз возвращает qr как data URL. Не логируйте содержимое AuthState.

`auth("forget")` очищает историю и учётные данные локального слота на сервере. `remove()` удаляет весь слот. Эти действия необратимы. Удалённую сессию при необходимости отзовите в самом мессенджере.

- `markRead(key, lastId, remote)` сверяет последнее сообщение и по умолчанию меняет локальный счётчик. Для переноса отметки в мессенджер укажите true.
- `react(key, id, emoji)` принимает 👍, ❤️, 😂, 🔥, 👏 или 😢.
- `avatar(key)` и `download(key, id, index)` возвращают объект с полем base64. Используйте index из files.
- `upload({ key, name, base64, caption, reply })` отправляет файл до 24 МиБ. Имя без каталогов, Base64 стандартный без префикса data URL. Для больших файлов увеличьте timeoutMs до 100000.

Для личного шлюза используйте токен владельца только на своих доверенных устройствах. Он разрешает создавать и удалять профили даже при выключенной отправке. MCP требует отдельного токена.

## Синхронизация, имена и медиа

`changes({ since, waitMs })` возвращает курсор конкретного профиля и флаг changed. Первый вызов возвращает changed=true. Передайте полученный курсор в следующий вызов. При изменениях перечитайте список и открытый диалог. При тайм-ауте changed=false. Запрос не скачивает вложения и не подтверждает прочтение. Максимальное ожидание — 20 секунд. При перезапуске шлюза обновите снимок по новому курсору.

```ts
let cursor: string | undefined;
while (screenIsOpen()) {
  const change = await account.changes(cursor ? { since: cursor, waitMs: 15000 } : {});
  if (change.changed) {
    const dialogs = await account.chats();
    await renderDialogs(dialogs);
  }
  cursor = change.cursor;
}
```

При ошибке связи возобновляйте наблюдение с задержкой. Держите один ожидающий запрос на профиль. В списке показывайте `chat.nickname || chat.title`, в истории — `message.author`. Сервис может не раскрывать имя или аватар собеседника.

У каждого элемента `message.files` есть kind и index. Если мессенджер передал MIME-тип, он доступен в mimeType. Получите байты через `mediaBytes(await account.download(message.key, message.id, file.index))`. Аналогично работает avatar. Ограничивайте размер кэша и очищайте его при выходе из аккаунта.

В upload передайте kind. Для фото используйте photo с JPEG или PNG, для музыки — audio, для видео — video с MP4, для файла — document. Для голосового укажите voice, положительную длительность duration в целых секундах и файл .ogg или .opus с одной дорожкой моно Opus в контейнере Ogg. SDK не записывает звук и не перекодирует его. В MAX обычное аудио отправляется как файл. Для входящих вложений используйте фактический тип и индекс из сообщения.

```ts
await account.upload({
  key: chat.key, kind: "voice", name: "voice.ogg", duration: 5,
  base64: mediaBase64(recordingBytes)
});
```

Вызывайте markRead с идентификатором последнего показанного сообщения. При CHANGED_CHAT перечитайте историю и дождитесь показа нового сообщения. Фоновая синхронизация сама ничего не помечает прочитанным.

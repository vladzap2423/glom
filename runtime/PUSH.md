# Фоновая синхронизация

Приложение регистрируется в APNs или FCM и передаёт регистрационный токен своему серверу через защищённый канал. Владелец создаёт доступ к одному профилю через `issueDevice`. Приложению нужен выданный токен устройства. Главный токен остаётся у владельца.

Встраиваемый сервер подключает наблюдатель к выданному устройству. Пример использует [FCM HTTP v1](https://firebase.google.com/docs/cloud-messaging/send/v1-api) и [фоновые уведомления APNs](https://developer.apple.com/documentation/usernotifications/pushing-background-updates-to-your-app). Функции выдачи актуальных токенов провайдеров передаёт хост.

```ts
import { fcmWake, apnsWake, watchDevice } from "@pingvela/runtime";

const wake = platform === "ios"
  ? apnsWake({ topic: bundleId, registration, providerToken: getAppleJWT, sandbox: false })
  : fcmWake({ project: projectId, registration, accessToken: getGoogleAccessToken });
const stop = watchDevice(runtime, { deviceId, wake, intervalMs: 60000,
  onError: () => console.warn("Не удалось отправить сигнал обновления") });
// При выходе или смене регистрационного токена
stop();
```

По умолчанию раз в минуту проверяется появление входящих записей. В уведомлении нет текста, имён, UUID профиля или ключей чатов. Приложение заново получает changes, chats и messages после пробуждения. После перезапуска сервера подписки надо зарегистрировать заново. Основание для остановки наблюдения — отзыв устройства, истечение доступа, удаление аккаунта или вызов stop.

Сигналы могут пропускаться, включая восстановление истории, повторное использование SQLite rowid и сетевые ошибки. Приложение всегда обновляет историю при открытии. Проверки транспорта выполнялись с подставными ответами. Для проверки реальной доставки нужны настроенные приложения и учётные данные провайдеров.

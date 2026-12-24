# Локальные версии клиентов
- WhatsApp — [Baileys](https://github.com/WhiskeySockets/Baileys), npm @whiskeysockets/baileys 7.2.3, MIT. Локальные JS, типы и WAProto. Нормализация учитывает skipViewOnce. Зависимости закреплены напрямую в package.json. Вторая копия пакета из npm не нужна.
- MAX — [maxapi-python](https://pypi.org/project/maxapi-python/2.5.0/) 2.5.0, MIT. SHA-256 исходного wheel 20dcf9bfe658fd75434cc370f12c6a0114d85ee109309789c19174710cb8f479. В локальных моделях StickerAttachment.time и CallbackButton.intent необязательны. Сохранены лицензия и _data.
- Telegram — внешние tdl и prebuilt-tdlib из package-lock.json. Своей реализации MTProto в проекте нет.

Перед изменениями запустите node vendor/verify.cjs. Сравните обновление с исходной версией, проверьте лицензии, изменение сессий, сетевые обращения, логи и зависимости. Добавьте автономный тест на новый формат. После проверки отличий обновите эталон командой node vendor/verify.cjs --record. Повторите npm.cmd run verify:all, npm.cmd audit и npm.cmd audit --prefix engine. Скрипт python vendor/check-python.py обращается к PyPI. Для проверки подключений используйте только тестовые аккаунты. Контрольные суммы выявляют изменения относительно локального эталона и не удостоверяют безопасность исходного кода.

В декларации типов Baileys массив DOUBLE_BYTE_TOKENS описан как неизменяемые массивы строк. Сгенерированный список литералов удалён. Исполняемый код по-прежнему получает словари из protococktail/binary.

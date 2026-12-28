'use strict'
const labels = new Map([
  ['voice', 'Голосовое сообщение'],
  ['audio', 'Аудио'],
  ['video', 'Видео'],
  ['photo', 'Фото'],
  ['animation', 'Анимация'],
  ['sticker', 'Стикер'],
  ['document', 'Файл'],
])

function messagePreview(body, kind) {
  const text = body?.trim() || ''
  const placeholder =
    text === '[Сообщение]' || text === '［Сообщение］' || text === '［' + labels.get(kind) + '］'
  if (text && !(kind && placeholder)) return text
  return labels.get(kind) || (kind ? 'Вложение' : 'Сообщение')
}

function chatPreview(chat) {
  if (!chat.lastId && !chat.previewKind && !chat.preview?.trim()) return ''
  return messagePreview(chat.preview, chat.previewKind)
}
module.exports = { chatPreview, messagePreview }

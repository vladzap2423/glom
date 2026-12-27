import { useEffect, useState } from 'react'
import { Avatar, Dialog, chatTitle, accountName, invoke, sdk, fail } from './shared'
const labels = ['В фокусе', 'Позже', 'Готово']
const id = (c) => JSON.stringify([c.slot, c.key])
function Preview({ chat: c }) {
  const [messages, set] = useState(null)
  useEffect(() => {
    let current = true
    set(null)
    sdk(c.slot, 'messages', { key: c.key, localOnly: true, take: 6 })
      .then((rows) => {
        if (current)
          set(
            rows
              .filter((m) => m.key === c.key)
              .slice(0, 6)
              .reverse()
          )
      })
      .catch(() => {
        if (current) set(false)
      })
    return () => {
      current = false
    }
  }, [c.slot, c.key, c.lastId, c.lastTime, c.p.revision])
  if (!messages?.length)
    return (
      <p>
        {messages === null
          ? 'Загрузка…'
          : messages === false
            ? 'Не удалось загрузить историю'
            : 'Нет локальных сообщений'}
      </p>
    )
  return (
    <div className="beaconPreview">
      {messages.map((m) => (
        <p key={m.id}>
          <strong>{m.author || 'Сообщение'}</strong> {m.body || 'Вложение'}
        </p>
      ))}
    </div>
  )
}
export function Beacon({ rows, close, choose }) {
  const [tab, select] = useState(0),
    [selected, pick] = useState(''),
    [now, tick] = useState(Date.now)
  useEffect(() => {
    const t = setInterval(() => tick(Date.now()), 1000)
    return () => clearInterval(t)
  }, [])
  const queues = [[], [], []]
  for (const c of rows) {
    if (c.pref.archived) continue
    const mark = c.pref.beacon
    const changed = mark && mark.head !== (c.lastId || c.lastTime) && c.unread > 0
    if (!mark && !c.unread) continue
    const index = !mark || changed ? 0 : mark.until === null ? 2 : mark.until > now ? 1 : 0
    queues[index].push({ ...c, priority: changed ? 1 : mark ? 0 : /[?？]/.test(c.preview) ? 2 : 3 })
  }
  const list = queues[tab].sort((a, b) =>
    tab === 1
      ? a.pref.beacon.until - b.pref.beacon.until
      : a.priority - b.priority || b.lastTime - a.lastTime
  )
  const current = list.find((c) => id(c) === selected) || list[0]
  function mark(value) {
    invoke('pref', { slot: current.slot, key: current.key, action: 'beacon', value }).catch(fail)
  }
  return (
    <Dialog wide title="Маяк" close={close}>
      <div className="filters">
        {labels.map((label, i) => (
          <button
            key={label}
            className={tab === i ? 'active' : ''}
            onClick={() => {
              select(i)
              pick('')
            }}
          >
            {label} · {queues[i].length}
          </button>
        ))}
      </div>
      {current ? (
        <div className="beaconGrid">
          <div>
            {list.map((c) => (
              <button
                key={id(c)}
                className={'chatRow ' + (current === c ? 'selected' : '')}
                onClick={() => pick(id(c))}
              >
                <Avatar c={c} p={c.p} size={34} />
                <span className="clip">
                  {chatTitle(c)}
                  <small className="clip">{accountName(c.p)}</small>
                </span>
              </button>
            ))}
          </div>
          <section>
            <strong>{chatTitle(current)}</strong>
            <small>
              {tab === 1
                ? new Date(current.pref.beacon.until).toLocaleString('ru')
                : 'Локальный просмотр без отметки о прочтении'}
            </small>
            <Preview key={id(current)} chat={current} />
            <footer>
              {tab !== 0 && (
                <button className="ghost" onClick={() => mark('focus')}>
                  В фокус
                </button>
              )}
              <button className="ghost" onClick={() => mark('hour')}>
                На час
              </button>
              <button className="ghost" onClick={() => mark('tomorrow')}>
                До завтра
              </button>
              {tab !== 2 && (
                <button className="ghost" onClick={() => mark('done')}>
                  Готово
                </button>
              )}
              <button className="primary" onClick={() => choose(current.key, current.slot)}>
                Открыть чат
              </button>
            </footer>
          </section>
        </div>
      ) : (
        <p className="empty">В этой очереди пока нет чатов</p>
      )}
    </Dialog>
  )
}

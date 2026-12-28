import { useEffect, useRef, useState } from 'react'
import { Avatar, Dialog, chatTitle, accountName, invoke, sdk, fail } from './shared'
import { messagePreview } from '../app/preview.cjs'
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
          <strong>{m.author || 'Сообщение'}</strong> {messagePreview(m.body, m.files?.[0]?.kind)}
        </p>
      ))}
    </div>
  )
}
// Keep the existing per-chat beacon record so older queues migrate in place.
export function taskTab(c) {
  const mark = c.pref.beacon
  if (!mark) return !c.pref.archived && c.unread > 0 ? 0 : -1
  return mark.until === null ? 2 : mark.until > 0 ? 1 : 0
}
function localDate(ms) {
  const date = new Date(ms)
  return new Date(ms - date.getTimezoneOffset() * 60000).toISOString().slice(0, 16)
}
function TaskDetails({ current, choose }) {
  const { slot, key, pref } = current
  const [when, setWhen] = useState(null)
  const [invalid, warn] = useState(false)
  const [note, setNote] = useState(pref.beacon?.note || '')
  const saved = useRef(note)
  function save() {
    if (saved.current === note) return
    saved.current = note
    invoke('pref', { slot, key, action: 'taskNote', value: note }).catch(fail)
  }
  const pending = useRef()
  pending.current = save
  useEffect(() => () => pending.current(), [])
  useEffect(() => {
    const t = setTimeout(save, 500)
    return () => clearTimeout(t)
  }, [note])
  function mark(value) {
    save()
    invoke('pref', { slot, key, action: 'beacon', value }).catch(fail)
  }
  return (
    <section>
      <strong>{chatTitle(current)}</strong>
      <small>Последние сообщения без отметки о прочтении</small>
      <Preview chat={current} />
      <textarea
        className="taskNote"
        aria-label="Заметка к задаче"
        placeholder="Личная заметка · сохраняется на этом компьютере"
        rows={2}
        maxLength={1000}
        value={note}
        onChange={(e) => setNote(e.target.value)}
        onBlur={save}
      />
      {when !== null && (
        <form
          className="taskDate"
          onSubmit={(e) => {
            e.preventDefault()
            const time = new Date(when).getTime()
            if (!(time > Date.now()) || localDate(time) !== when) return warn(true)
            mark(time)
            setWhen(null)
          }}
        >
          <input
            aria-label="Дата и время"
            type="datetime-local"
            required
            value={when}
            onChange={(e) => {
              warn(false)
              setWhen(e.target.value)
            }}
          />
          <button className="primary">Напомнить</button>
          <button type="button" className="ghost" onClick={() => setWhen(null)}>
            Отмена
          </button>
          {invalid && <small role="alert">Выберите дату и время в будущем.</small>}
        </form>
      )}
      <footer>
        {taskTab(current) !== 0 && (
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
        <button
          className="ghost"
          onClick={() => {
            warn(false)
            setWhen(localDate(pref.beacon?.until || Date.now() + 3600000))
          }}
        >
          Выбрать дату
        </button>
        {taskTab(current) !== 2 && (
          <button className="ghost" onClick={() => mark('done')}>
            Готово
          </button>
        )}
        <button className="primary" onClick={() => choose(key, slot)}>
          Открыть чат
        </button>
      </footer>
    </section>
  )
}
export function Beacon({ rows, close, choose, initial }) {
  const [tab, select] = useState(0)
  const [selected, pick] = useState(initial?.key ? id(initial) : '')
  const queues = [[], [], []]
  for (const c of rows) {
    const index = taskTab(c)
    if (index < 0) continue
    queues[index].push({ ...c, priority: c.pref.beacon ? 0 : /[?？]/.test(c.preview) ? 1 : 2 })
  }
  const list = queues[tab].sort((a, b) =>
    tab === 1
      ? a.pref.beacon.until - b.pref.beacon.until
      : a.priority - b.priority || b.lastTime - a.lastTime
  )
  const current = list.find((c) => id(c) === selected) || list[0]
  return (
    <Dialog wide title="Задачи" close={close}>
      <p className="taskHint">
        Здесь собраны непрочитанные чаты всех аккаунтов и ваши задачи. Добавьте чат правой кнопкой мыши и
        назначьте напоминание.
      </p>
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
                  {tab === 1 && (
                    <small className="taskTime">
                      {new Date(c.pref.beacon.until).toLocaleString('ru', {
                        dateStyle: 'short',
                        timeStyle: 'short',
                      })}
                    </small>
                  )}
                </span>
              </button>
            ))}
          </div>
          <TaskDetails key={id(current)} current={current} choose={choose} />
        </div>
      ) : (
        <p className="empty">В этой очереди пока нет чатов</p>
      )}
    </Dialog>
  )
}

import { useEffect, useState } from 'react'
import {
  UsersRound,
  Palette,
  Bell,
  AudioLines,
  Bot,
  ShieldCheck,
  HardDrive,
  Check,
  Plus,
  ChevronRight,
  Trash2,
  ArrowUpCircle,
  Copy,
  Power,
  LogIn,
  Settings2,
} from 'lucide-react'
import {
  Dialog,
  Toggle,
  Confirm,
  Button,
  Logo,
  palette,
  invoke,
  toast,
  fail,
  accountName,
} from './shared'
function Account({ p, login, confirm }) {
  const [name, set] = useState(p.name)
  const update = (opts) => invoke('profile', { slot: p.slot, ...opts }).catch(fail)
  return (
    <article className="account">
      <div className="row">
        <Logo p={p} />
        <div className="stretch">
          <strong>{p.source}</strong> <i className={'dot ' + (p.ready && p.connected ? 'online' : '')} />
          <small>
            {!p.ready ? 'Вход не завершён' : p.phone || (p.connected ? 'Подключён' : 'Нет соединения')}
          </small>
        </div>
        {(!p.ready || !p.connected) && (
          <Button title={p.ready ? 'Войти' : 'Продолжить вход'} onClick={() => login(p)}>
            <LogIn />
          </Button>
        )}
        <Button
          title="Удалить аккаунт с компьютера"
          onClick={() =>
            confirm({
              title: 'Удалить аккаунт?',
              text:
                'С этого компьютера будут удалены ключи и локальная история ' +
                accountName(p) +
                '. В мессенджере профиль сохранится. Для отзыва сеанса используйте раздел устройств в ' +
                p.source +
                '.',
              action: 'Удалить с ПК',
              accept: () => invoke('remove', { slot: p.slot }),
            })
          }
        >
          <Trash2 />
        </Button>
      </div>
      <label>
        Название в PingVela
        <input
          maxLength={48}
          value={name}
          onChange={(e) => set(e.target.value)}
          onBlur={() => {
            if (!name.trim()) set(p.name)
            else update({ name })
          }}
          onKeyDown={(e) => {
            if (e.key === 'Enter') e.target.blur()
          }}
        />
      </label>
      <div className="colors">
        {palette.map((color) => (
          <button
            key={color}
            style={{ background: color }}
            aria-label={'Цвет ' + color}
            aria-pressed={p.color === color}
            onClick={() => update({ color })}
          >
            {p.color === color && <Check />}
          </button>
        ))}
        <input
          type="color"
          title="Свой цвет"
          value={p.color}
          onChange={(e) => update({ color: e.target.value })}
        />
      </div>
    </article>
  )
}
const tabs = [
  ['Аккаунты', UsersRound],
  ['Внешний вид', Palette],
  ['Уведомления', Bell],
  ['Чаты и голосовые', AudioLines],
  ['Агенты MCP', Bot],
  ['Система', Settings2],
]
export function Settings({ profiles, settings, close, login, agent, setAgent, version }) {
  const [pos, select] = useState(profiles.length ? 0 : 1),
    [prompt, confirm] = useState(null),
    [err, error] = useState(''),
    [busy, wait] = useState(false)
  const set = (key, value) => invoke('setting', { key, value }).catch(fail)
  const toggle = (key, label, description) => (
    <Toggle {...{ label, description }} value={settings[key]} onChange={(v) => set(key, v)} />
  )
  const options = (key, label, values) => (
    <label className="setting">
      {label}
      <select
        value={settings[key]}
        onChange={(e) => set(key, typeof settings[key] === 'number' ? +e.target.value : e.target.value)}
      >
        {Object.entries(values).map(([v, n]) => (
          <option value={v} key={v}>
            {n}
          </option>
        ))}
      </select>
    </label>
  )
  async function action(act, value) {
    error('')
    wait(true)
    try {
      setAgent(await invoke('agent', { action: act, value }))
      if (act === 'copy') error('Ключ скопирован на 60 секунд. Не передавайте его другим людям.')
    } catch (e) {
      const current = await invoke('get').catch(() => null)
      if (current) setAgent(current.agent)
      error(
        e.message === 'STORAGE_ERROR'
          ? 'MCP остановлен. Проверьте место на диске и повторите настройку доступа.'
          : 'Не удалось изменить доступ. Проверьте, запущена ли другая копия PingVela.'
      )
    } finally {
      wait(false)
    }
  }
  return (
    <Dialog wide title="Настройки" close={close}>
      <div className="preferences">
        <nav>
          {tabs.map(([label, Icon], i) => (
            <button key={i} className={pos === i ? 'active' : ''} onClick={() => select(i)}>
              <Icon />
              {label}
            </button>
          ))}
          <small>PingVela {version}</small>
        </nav>
        <section key={pos}>
          <h3>{tabs[pos][0]}</h3>
          {pos === 0 && (
            <>
              {profiles.map((p) => (
                <Account key={p.slot} p={p} login={login} confirm={confirm} />
              ))}
              <button className="ghost" onClick={() => login()}>
                <Plus />
                Добавить аккаунт
              </button>
            </>
          )}
          {pos === 1 && (
            <>
              {options('theme', 'Тема', { system: 'Системная', dark: 'Тёмная', light: 'Светлая' })}
              {options('density', 'Список чатов', { normal: 'Обычный', compact: 'Компактный' })}
              {options('scale', 'Текст сообщений', {
                90: '90 %',
                100: '100 %',
                110: '110 %',
                120: '120 %',
              })}
              <h4>Цвет аккаунта</h4>
              <p>Цвет значка повторяется в списке чатов и в заголовке переписки.</p>
              <button className="link" onClick={() => select(0)}>
                Настроить аккаунты
                <ChevronRight />
              </button>
            </>
          )}
          {pos === 2 && (
            <>
              {toggle('notify', 'Уведомления Windows', 'Для новых входящих из всех аккаунтов.')}
              {toggle('preview', 'Показывать имя и текст', 'Отключите для приватных уведомлений.')}
              {toggle('sound', 'Звук уведомления', 'Используется системный звук Windows.')}
              <h4>Без звука</h4>
              {profiles
                .filter((p) => p.ready)
                .flatMap((p) =>
                  p.chats
                    .filter((c) => c.pref.muted)
                    .map((c) => (
                      <div key={c.key} className="setting">
                        <span>
                          {c.title}
                          <small>{p.name}</small>
                        </span>
                        <button
                          className="link"
                          onClick={() =>
                            invoke('pref', { slot: p.slot, key: c.key, action: 'muted', value: false })
                          }
                        >
                          Включить
                        </button>
                      </div>
                    ))
                )}
              <p>
                Меню беседы доступно по правой кнопке мыши. Там можно отключить уведомления только для
                выбранного чата.
              </p>
            </>
          )}
          {pos === 3 && (
            <>
              {toggle(
                'autoRead',
                'Отмечать прочитанным',
                'Когда окно активно и видно последнее сообщение.'
              )}
              {toggle(
                'enter',
                'Отправлять по Enter',
                'Shift + Enter добавляет строку. При отключении используйте Ctrl + Enter.'
              )}
              {toggle('autoPhoto', 'Загружать фотографии автоматически')}
              <h4>Голосовые</h4>
              {toggle(
                'automatic',
                'Автоматически распознавать речь',
                'Текст свёрнут под плеером. Обработка выполняется на этом компьютере.'
              )}
              {options('language', 'Язык речи', { ru: 'Русский', auto: 'Определять', en: 'Английский' })}
            </>
          )}
          {pos === 4 && (
            <>
              <Toggle
                disabled={busy}
                value={agent.running}
                label="Доступ для агентов"
                description="Один локальный клиент. Доступ ко всем чатам и группам по секретному ключу."
                onChange={(v) => action(v ? 'on' : 'off')}
              />
              <Toggle
                disabled={busy || !agent.running}
                value={agent.auto}
                label="Запускать вместе с PingVela"
                description="После перезапуска доступ восстановится автоматически."
                onChange={(v) => action('auto', v)}
              />
              <Toggle
                disabled={busy || !agent.running}
                value={agent.directSend}
                label="Отправлять без подтверждения"
                description="С ключом можно писать от имени всех аккаунтов."
                onChange={(v) =>
                  v
                    ? confirm({
                        title: 'Разрешить отправку?',
                        text: 'Клиент с действующим ключом сможет отправлять сообщения во все подключённые чаты без проверки.',
                        action: 'Разрешить',
                        accept: () => action('direct', true),
                      })
                    : action('direct', false)
                }
              />
              {agent.error && (
                <p className="error">Не удалось запустить MCP. Попробуйте включить вручную.</p>
              )}
              {agent.exists && (
                <>
                  <h4>Подключение по stdio</h4>
                  <small>Команда и первый аргумент</small>
                  <code>
                    {agent.node}
                    {'\n'}
                    {agent.script}
                  </code>
                  <p>
                    Сохраните ключ в переменной окружения <b>PINGVELA_MCP_TOKEN</b> только для этого
                    клиента.
                  </p>
                  <button className="ghost" disabled={busy} onClick={() => action('copy')}>
                    <Copy />
                    Копировать ключ
                  </button>
                  <div className="actions">
                    <button
                      className="link"
                      onClick={() =>
                        confirm({
                          title: 'Сменить ключ?',
                          action: 'Сменить',
                          text: 'Старый ключ сразу перестанет работать.',
                          accept: () => action('renew'),
                        })
                      }
                    >
                      Сменить ключ
                    </button>
                    <button
                      className="link red"
                      onClick={() =>
                        confirm({
                          title: 'Отозвать доступ?',
                          action: 'Отозвать',
                          text: 'MCP будет остановлен, а ключ удалён.',
                          accept: () => action('revoke'),
                        })
                      }
                    >
                      Отозвать доступ
                    </button>
                  </div>
                </>
              )}
              {err && <p>{err}</p>}
            </>
          )}
          {pos === 5 && (
            <>
              {toggle('startup', 'Запускать при входе в Windows', 'Открывать в области уведомлений.')}
              {toggle('tray', 'Сворачивать в трей при закрытии', 'Получать сообщения при закрытом окне.')}
              <h4>Данные на компьютере</h4>
              <button
                className="ghost"
                onClick={() =>
                  confirm({
                    title: 'Очистить кэш?',
                    text: 'Сохранённые аватарки и расшифровки будут удалены. Сообщения и аккаунты сохранятся.',
                    action: 'Очистить',
                    accept: () => invoke('clear'),
                  })
                }
              >
                <HardDrive />
                Очистить кэш
              </button>
              <h4>PingVela {version} · Windows x64</h4>
              <p>Выберите новый установщик. Файл подписи .exe.json должен лежать рядом с ним.</p>
              <button
                className="ghost"
                onClick={async () => {
                  try {
                    await invoke('upgrade')
                  } catch {
                    error('Проверьте версию и файл подписи обновления.')
                  }
                }}
              >
                <ArrowUpCircle />
                Установить обновление
              </button>
              {err && <small className="error">{err}</small>}
              <button className="link red" onClick={() => invoke('frame', 'quit')}>
                <Power />
                Выйти из PingVela
              </button>
            </>
          )}
        </section>
      </div>
      {prompt && <Confirm {...prompt} close={() => confirm(null)} />}
    </Dialog>
  )
}

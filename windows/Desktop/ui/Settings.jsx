import accents from '../app/accents.cjs'
import { Outline } from './Folders'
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
  Pencil,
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
  const [editing, setEditing] = useState(false)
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
          title={editing ? 'Свернуть настройки аккаунта' : 'Изменить название и цвет'}
          aria-expanded={editing}
          onClick={() => setEditing((open) => !open)}
        >
          <Pencil />
        </Button>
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
      {editing && (
        <>
          <label>
            Название в Glom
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
        </>
      )}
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
export function Settings({ profiles, settings, close, login, agent, setAgent, version, core, release }) {
  const [cache, usage] = useState(null)
  const mib = (n) => (n / 1048576).toLocaleString('ru-RU', { maximumFractionDigits: 2 }) + ' МиБ'
  const [pos, select] = useState(profiles.length ? 0 : 1),
    [prompt, confirm] = useState(null),
    [err, error] = useState(''),
    [busy, wait] = useState(false)
  useEffect(() => {
    if (pos !== 5) return
    let live = true
    invoke('cacheUsage')
      .then((v) => {
        if (live) usage(v)
      })
      .catch(fail)
    return () => {
      live = false
    }
  }, [pos, settings.cacheDays, settings.cacheLimit])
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
          : 'Не удалось изменить доступ. Проверьте, запущена ли другая копия Glom.'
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
          <small>Glom {version}</small>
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
              {options('theme', 'Тема', {
                system: 'Системная',
                dark: 'Тёмная (Super AMOLED)',
                light: 'Светлая',
              })}
              <div className="setting">
                <span>Основной цвет</span>
                <div className="bubblePalette accentPalette" role="group" aria-label="Основной цвет">
                  {Object.entries(accents).map(([hex, label]) => (
                    <button key={hex} title={label} aria-label={'Основной цвет · ' + label}
                      aria-pressed={settings.accent === hex} style={{ background: hex }}
                      onClick={() => set('accent', hex)}>
                      {settings.accent === hex && <Check size={16} strokeWidth={3} />}
                    </button>
                  ))}
                </div>
              </div>
              {toggle(
                'lowPower',
                'Для слабых ПК',
                'Без пульсации, неоновой обводки и переходов. Уменьшает запас строк и кэш аватаров в памяти.'
              )}
              {options('chatWidth', 'Ширина списка чатов', {
                max: 'Максимальная',
                min: 'Минимальная',
                icons: 'Только иконки',
              })}
              {options('density', 'Список чатов', { normal: 'Обычный', compact: 'Компактный' })}
              {options('scale', 'Текст сообщений', {
                90: '90 %',
                100: '100 %',
                110: '110 %',
                120: '120 %',
              })}
              {!settings.lowPower && <>
              <h4>Обводка мессенджеров и папок</h4>
              <div className="setting outlineSetting">
                <span className="outlineSample" aria-hidden="true">
                  <UsersRound size={20} />
                  <Outline sample />
                </span>
                <div className="bubblePalette outlinePalette" role="group" aria-label="Цвет обводки">
                  {Object.entries({
                    '#c1fa45': 'Лайм',
                    '#b36aff': 'Неоновый фиолетовый',
                    '#689cff': 'Синий',
                    '#44e2ff': 'Голубой',
                    '#35e4af': 'Мятный',
                    '#ffca61': 'Янтарный',
                    '#ff71ae': 'Розовый',
                    '#e1fbfa': 'Белый',
                  }).map(([hex, label]) => (
                    <button
                      key={hex}
                      title={label}
                      aria-label={'Обводка · ' + label}
                      aria-pressed={settings.outlineColor === hex}
                      style={{ background: hex }}
                      onClick={() => set('outlineColor', hex)}
                    >
                      {settings.outlineColor === hex && <Check size={16} strokeWidth={3} />}
                    </button>
                  ))}
                </div>
              </div>
              {toggle(
                'outlineGlow',
                'Неоновое свечение',
                'Мягкое свечение плавно движется по контуру мессенджера и папок'
              )}
              </>}
              <h4>Фон сообщений</h4>
              {['incomingColor', 'outgoingColor'].map((key, i) => (
                <div className="setting" key={key}>
                  {i ? 'Исходящие' : 'Входящие'}
                  <div className="bubblePalette">
                    {Object.entries({
                      default: 'По умолчанию',
                      mint: 'Мятный',
                      blue: 'Синий',
                      purple: 'Сиреневый',
                      rose: 'Розовый',
                      sand: 'Песочный',
                      gray: 'Серый',
                    }).map(([v, n]) => (
                      <button
                        key={v}
                        title={n}
                        aria-label={(i ? 'Исходящие' : 'Входящие') + ' · ' + n}
                        aria-pressed={settings[key] === v}
                        style={{
                          background:
                            v === 'default' ? (i ? 'var(--out)' : 'var(--in)') : 'var(--tone-' + v + ')',
                        }}
                        onClick={() => set(key, v)}
                      >
                        {settings[key] === v && <Check size={14} />}
                      </button>
                    ))}
                  </div>
                </div>
              ))}
              <h4>Цвет аккаунта</h4>
              <p>Выберите цвет в настройках аккаунта.</p>
              <button className="link" onClick={() => select(0)}>
                Настроить аккаунты
                <ChevronRight />
              </button>
            </>
          )}
          {pos === 2 && (
            <>
              {toggle('notify', 'Уведомления Windows', 'Для входящих сообщений и напоминаний о задачах.')}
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
                label="Запускать вместе с Glom"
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
                    Сохраните ключ в переменной окружения <b>GLOM_MCP_TOKEN</b> только для этого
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
              <h4>Кэш приложения {cache && '· ' + mib(cache.previews + cache.media)}</h4>
              {cache && (
                <p>
                  Аватары и расшифровки · {mib(cache.previews)}
                  <br />
                  Медиа MAX и WhatsApp · {mib(cache.media)}
                </p>
              )}
              {options('cacheLimit', 'Общий лимит', {
                64: '64 МиБ',
                128: '128 МиБ',
                256: '256 МиБ',
                512: '512 МиБ',
                1024: '1 ГиБ',
              })}
              {options('cacheDays', 'Хранить кэш', {
                1: '1 день',
                7: '7 дней',
                30: '30 дней',
                90: '90 дней',
                0: 'До лимита',
              })}
              <p>
                Проверка при запуске и каждые 15 минут. Медиа MAX и WhatsApp хранятся до 7 дней. Файлами
                Telegram управляет сам Telegram. История и сохранённые вручную файлы остаются.
              </p>
              <button
                className="ghost"
                onClick={() =>
                  confirm({
                    title: 'Очистить кэш?',
                    text: 'Кэш медиа MAX и WhatsApp, аватары и расшифровки будут удалены. Сообщения и аккаунты сохранятся.',
                    action: 'Очистить',
                    accept: () => invoke('clear').then(usage),
                  })
                }
              >
                <HardDrive />
                Очистить кэш
              </button>
              <h4>Glom {version} · Windows x64</h4>
              {core && (
                <p>
                  Glom Core {core.version} · сборка {core.revision}
                </p>
              )}
              {options('updateMinutes', 'Проверять обновления', {
                5: 'Каждые 5 минут',
                30: 'Каждые 30 минут',
                60: 'Каждый час',
                240: 'Каждые 4 часа',
                1440: 'Раз в день',
              })}
              <p>
                Проверяем при запуске и с выбранной частотой, даже в трее. Чтобы скачать и установить
                обновление, нажмите на стрелку. Glom перезапустится.
              </p>
              <div className="row">
                <p role="status">
                  {release?.version
                    ? 'Версия ' +
                      release.version +
                      ' · ' +
                      (release.percent != null
                        ? 'Загрузка ' + release.percent + '%'
                        : 'Доступно обновление')
                    : release?.checked
                      ? 'Установлена последняя версия'
                      : 'Обновления ещё не проверены'}
                </p>
                {release?.version && release.percent == null && (
                  <button
                    className="icon"
                    title="Скачать обновление и перезапустить"
                    onClick={() => invoke('installRelease', { version: release.version }).catch(fail)}
                  >
                    <ArrowUpCircle />
                  </button>
                )}
              </div>
              <button
                className="ghost"
                onClick={async () => {
                  try {
                    const r = await invoke('checkRelease')
                    toast(
                      r.version
                        ? 'Версия ' +
                            r.version +
                            ' · ' +
                            (r.delta ? 'Только изменения' : 'Полный пакет') +
                            ' · ' +
                            (r.bytes / 1048576).toFixed(1) +
                            ' МБ'
                        : 'Установлена последняя версия'
                    )
                  } catch (e) {
                    toast(
                      e.message === 'UPDATE_NO_BASE'
                        ? 'Для этой версии нужен полный установщик Glom'
                        : 'Не удалось проверить обновления на GitHub'
                    )
                  }
                }}
              >
                <ArrowUpCircle />
                Проверить обновления
              </button>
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
                Установить из файла
              </button>
              {err && <small className="error">{err}</small>}
              <button className="link red" onClick={() => invoke('frame', 'quit')}>
                <Power />
                Выйти из Glom
              </button>
            </>
          )}
        </section>
      </div>
      {prompt && <Confirm {...prompt} close={() => confirm(null)} />}
    </Dialog>
  )
}

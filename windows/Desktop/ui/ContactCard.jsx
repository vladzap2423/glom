import { useState } from 'react'
import { X, Copy, Link2, Unlink, Check } from 'lucide-react'
import {
  Avatar,
  Button,
  Logo,
  Toggle,
  Confirm,
  Dialog,
  chatTitle,
  invoke,
  toast,
  fail,
  accountName,
} from './shared'
import { phone, personal, channels } from './contacts.mjs'
import './contacts.css'

export function ContactCard({ c, directory, rules, save, settings, all, close, choose }) {
  const [query, search] = useState(''),
    [picker, pick] = useState(false),
    [confirm, ask] = useState(null)
  const list = channels(c),
    keys = list.map((x) => x.key)
  const nums = [...new Set(list.map(phone).filter(Boolean))]
  const options = directory.filter(
    (d) =>
      channels(d).every(
        (x) =>
          personal(x) &&
          !list.some((y) => x.p.source === y.p.source) &&
          !!x.pref.archived === !!c.pref.archived
      ) &&
      channels(d).some((x) =>
        (chatTitle(x) + ' ' + phone(x) + ' ' + accountName(x.p))
          .toLowerCase()
          .includes(query.trim().toLowerCase())
      )
  )
  function connect(d) {
    const other = channels(d),
      joined = [...keys, ...other.map((x) => x.key)]
    ask({
      title: 'Объединить контакты?',
      text:
        chatTitle(c) +
        ' и ' +
        chatTitle(d) +
        ' · ' +
        other.map((x) => accountName(x.p)).join(', ') +
        '. Проверьте получателя. Если это разные люди, ответ может попасть не тому человеку. Истории останутся раздельными.',
      action: 'Объединить',
      accept: async () => {
        await save({
          manual: [
            ...rules.manual.filter((pair) => !pair.every((k) => joined.includes(k))),
            ...joined.slice(1).map((k) => [joined[0], k]),
          ],
          blocked: rules.blocked.filter((pair) => !pair.every((k) => joined.includes(k))),
        })
        pick(false)
        close()
      },
    })
  }
  function detach(x) {
    const rest = keys.filter((k) => k !== x.key)
    ask({
      title: 'Отделить ' + x.p.source + '?',
      text: 'Чат вернётся в список отдельно. Автоматическая связь с этими профилями будет отключена.',
      action: 'Отделить',
      accept: async () => {
        await save({
          manual: [
            ...rules.manual.filter((pair) => !pair.every((k) => keys.includes(k))),
            ...rest.slice(1).map((k) => [rest[0], k]),
          ],
          blocked: [...rules.blocked, ...rest.map((k) => [x.key, k])],
        })
        close()
      },
    })
  }
  return (
    <div className="personCard">
      <div className="row">
        <h3 className="stretch">О контакте</h3>
        <Button title="Закрыть карточку" onClick={close}>
          <X />
        </Button>
      </div>
      <div className="personHero">
        <Avatar c={c} p={c.p} size={84} badge={false} viewable />
        <h3>{chatTitle(c)}</h3>
        <small>{c.channels ? 'Объединённый контакт' : c.p.source}</small>
      </div>
      <div className="personBox">
        {nums.length ? (
          nums.map((n) => (
            <div key={n} className="row">
              <div className="stretch">
                <small>Телефон</small>
                <strong>{n}</strong>
              </div>
              <Button
                title="Скопировать номер"
                onClick={() =>
                  invoke('copy', n)
                    .then(() => toast('Номер скопирован'))
                    .catch(fail)
                }
              >
                <Copy />
              </Button>
            </div>
          ))
        ) : (
          <div className="row">Номер недоступен</div>
        )}
      </div>
      <h4>Профили · {list.length}</h4>
      <div className="personBox">
        {list.map((x) => (
          <div className="row" key={x.key}>
            <Logo p={x.p} size={30} />
            <div className="stretch">
              <b>{x.p.source}</b>
              <small>
                {[x.username ? '@' + x.username : '', phone(x)].filter(Boolean).join(' · ') ||
                  'Номер недоступен'}
              </small>
            </div>
            {c.channels && (
              <Button title={'Отделить ' + x.p.source} onClick={() => detach(x)}>
                <Unlink />
              </Button>
            )}
          </div>
        ))}
      </div>
      {all ? (
        <>
          <button className="joinAction" onClick={() => pick(true)}>
            <Link2 size={17} />
            Объединить вручную
          </button>
          <Toggle
            label="Объединять по номеру"
            value={settings.autoContacts}
            onChange={(value) => invoke('setting', { key: 'autoContacts', value }).catch(fail)}
            description="Только точные совпадения во «Всех чатах». Ручные связи сохраняются."
          />
        </>
      ) : (
        <button
          className="joinAction"
          onClick={() => {
            close()
            choose(c.key, '')
          }}
        >
          Открыть во «Всех чатах»
        </button>
      )}
      {picker && (
        <Dialog title="Объединить контакты" close={() => pick(false)}>
          <input
            className="personSearch"
            placeholder="Имя или номер"
            value={query}
            onChange={(e) => search(e.target.value)}
          />
          {!options.length && <p>Нет подходящих личных чатов из других мессенджеров.</p>}
          {options.map((x) => (
            <button key={x.key} className="personOption" onClick={() => connect(x)}>
              <Logo p={x.p} size={26} />
              <span>
                {chatTitle(x)}
                <small>
                  {accountName(x.p)} · {phone(x) || 'Номер недоступен'}
                </small>
              </span>
            </button>
          ))}
        </Dialog>
      )}
      {confirm && <Confirm {...confirm} close={() => ask(null)} />}
    </div>
  )
}
export function ChannelPicker({ list, current, manual, change, disabled }) {
  const [open, set] = useState(false)
  const label = current.p.source + ' · ' + (phone(current) || 'Номер недоступен')
  return (
    <div
      className="channelPick"
      onBlur={(e) => {
        if (!e.currentTarget.contains(e.relatedTarget)) set(false)
      }}
      onKeyDown={(e) => {
        if (e.key === 'Escape') set(false)
      }}
    >
      <button
        type="button"
        className="channelIcon"
        title={label}
        aria-label={'Выбрать мессенджер: ' + label}
        aria-expanded={open}
        disabled={disabled}
        onClick={() => set(!open)}
      >
        <Logo p={current.p} size={23} />
      </button>
      {open && (
        <div className="channelOptions">
          {[null, ...list].map((x) => (
            <button
              type="button"
              key={x?.key || 'auto'}
              onClick={() => {
                change(x?.key || '')
                set(false)
              }}
            >
              {x && <Logo p={x.p} size={22} />}
              <span className="stretch">
                {x?.p.source || 'Автоматически'}
                <small>{x ? accountName(x.p) : 'По последнему входящему'}</small>
              </span>
              {(manual || '') === (x?.key || '') && <Check size={16} />}
            </button>
          ))}
        </div>
      )}
    </div>
  )
}

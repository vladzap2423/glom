import { useEffect, useRef, useState } from 'react'
import {
  ArrowRight,
  ChevronLeft,
  LockKeyhole,
  Eye,
  EyeOff,
  KeyRound,
  Phone,
  QrCode,
  Settings2,
  ShieldCheck,
} from 'lucide-react'
import QRCode from 'qrcode'
import { Brand, Button, Logo, services, invoke, errorText, Spin } from './shared'
export function Login({ existing, profiles, back, success, settings }) {
  const [source, choose] = useState(existing?.source || 'MAX'),
    [phone, setPhone] = useState(''),
    [apiId, setId] = useState(''),
    [apiHash, setHash] = useState(''),
    [value, setValue] = useState(''),
    [reveal, show] = useState(false),
    [busy, setBusy] = useState(false),
    [auth, setAuth] = useState({ step: 'phone' }),
    [error, setError] = useState(''),
    [qr, setQr] = useState(''),
    [waiting, setWait] = useState(false)
  const slot = useRef(existing?.slot),
    previousProfiles = useRef(profiles),
    credentials = useRef(null),
    live = useRef(true),
    lock = useRef(false),
    verification = useRef(false)
  const step = auth.step || 'connecting',
    field = auth.fields?.[0],
    pass = step.endsWith('password'),
    pair = auth.pairingCode,
    phoneStep = step === 'phone' && !pair,
    telegram = source === 'Telegram' && !existing
  const need = telegram && (!/^\d{1,10}$/.test(apiId) || !/^[a-fA-F0-9]{32}$/.test(apiHash))
  useEffect(
    () => () => {
      live.current = false
    },
    []
  )
  useEffect(() => {
    let ok = true
    setQr('')
    if (auth.qr?.startsWith('data:image/png;base64,')) setQr(auth.qr)
    else if (auth.qr)
      QRCode.toDataURL(auth.qr, { margin: 2, width: 320 }).then((q) => {
        if (ok) setQr(q)
      })
    return () => {
      ok = false
    }
  }, [auth.qr])
  async function discard() {
    await invoke('discard', { slot: slot.current })
    slot.current = null
    credentials.current = null
  }
  async function reset(exit = false) {
    if (lock.current || !live.current) return false
    lock.current = true
    const old = slot.current
    setBusy(true)
    try {
      if (old && !existing) await discard()
      else if (old && source !== 'Telegram')
        await invoke('auth', { slot: old, input: { op: 'begin', fields: { method: 'cancel' } } })
      verification.current = false
      setAuth({ step: 'phone' })
      setValue('')
      setError('')
      setWait(false)
      show(false)
      if (exit) back()
      return true
    } catch (e) {
      setError(errorText(e))
      return false
    } finally {
      lock.current = false
      setBusy(false)
    }
  }
  async function run(op, fields = {}) {
    if (lock.current || !live.current) return
    lock.current = true
    if (op !== 'poll') {
      setBusy(true)
      setError('')
      show(false)
    }
    try {
      if (
        telegram &&
        op === 'begin' &&
        slot.current &&
        (credentials.current?.apiId !== apiId || credentials.current?.apiHash !== apiHash)
      ) {
        await discard()
      }
      if (!slot.current) {
        if (op !== 'begin' || !live.current) return
        slot.current = await invoke('create', { source, name: source, apiId, apiHash })
        if (telegram) credentials.current = { apiId, apiHash }
      }
      const slotId = slot.current
      const next =
        op === 'verify'
          ? await invoke('verify', { slot: slotId, url: auth.verificationUrl })
          : await invoke('auth', { slot: slotId, input: { op, fields } })
      if (!live.current || slot.current !== slotId) return
      if (next.step === 'ready') {
        success(slotId)
        return
      }
      setWait(!!(next.wait || next.qr || next.pairingCode) && !next.error)
      if (next.error) setError(next.note ? next.note + ' (' + next.error + ')' : errorText(next.error))
      if (step !== next.step || op === 'answer') setValue('')
      setAuth(next)
    } catch (e) {
      setError(errorText(e))
      setWait(false)
    } finally {
      lock.current = false
      setBusy(false)
    }
  }
  useEffect(() => {
    if (existing) run('poll')
  }, [])
  useEffect(() => {
    // A delayed discard event can arrive after the next slot has been created.
    const previous = previousProfiles.current
    previousProfiles.current = profiles
    if (
      slot.current &&
      previous.some((p) => p.slot === slot.current) &&
      !profiles.some((p) => p.slot === slot.current)
    ) {
      slot.current = null
      credentials.current = null
      verification.current = false
      setWait(false)
      setAuth({ step: 'phone' })
      setValue('')
      setError('')
      show(false)
    }
  }, [profiles])
  useEffect(() => {
    if (!waiting || busy) return
    const t = setTimeout(() => run('poll'), 1250)
    return () => clearTimeout(t)
  }, [auth, waiting, busy])
  useEffect(() => {
    if (step === 'max-verify' && !verification.current) {
      verification.current = true
      run('verify')
    }
  }, [step])
  const title = phoneStep
    ? 'Вход в аккаунт'
    : auth.qr
      ? 'Вход по QR-коду'
      : pair
        ? 'Привяжите устройство'
        : step === 'max-verify'
          ? 'Проверка MAX'
          : pass
            ? 'Пароль ' + source
            : field?.label || 'Подключаем ' + source
  return (
    <section className="login">
      <aside>
        <Brand />
      </aside>
      <section>
        <div className="loginNav">
          {back && (
            <button disabled={busy} onClick={() => reset(true)}>
              <ChevronLeft />К чатам
            </button>
          )}
          <Button title="Настройки" disabled={busy} onClick={settings}>
            <Settings2 />
          </Button>
        </div>
        <div className="loginBody">
          <form
            onSubmit={(e) => {
              e.preventDefault()
              if (!busy)
                phoneStep
                  ? run('begin', { method: 'phone', phone })
                  : (field || pass) && run('answer', { [field?.id || 'password']: value })
            }}
          >
            <h1>{title}</h1>
            {phoneStep ? (
              <>
                <p>Выберите мессенджер и введите свой номер.</p>
                <div className="services">
                  {services.map((s) => (
                    <button
                      type="button"
                      className={source === s ? 'chosen' : ''}
                      key={s}
                      disabled={busy || (!!existing && source !== s)}
                      onClick={async () => {
                        if (source !== s && (await reset())) choose(s)
                      }}
                    >
                      <Logo p={{ source: s }} size={26} />
                      {s}
                    </button>
                  ))}
                </div>
                {telegram && (
                  <>
                    <div className="creds">
                      <input
                        placeholder="API ID"
                        aria-label="API ID"
                        disabled={busy}
                        value={apiId}
                        onChange={(e) => setId(e.target.value.trim())}
                      />
                      <input
                        type="password"
                        aria-label="API Hash"
                        placeholder="API Hash"
                        disabled={busy}
                        value={apiHash}
                        onChange={(e) => setHash(e.target.value.trim())}
                      />
                    </div>
                    <small>
                      Личные ключи Telegram можно получить на{' '}
                      <button
                        type="button"
                        className="link"
                        onClick={() => invoke('external', 'https://my.telegram.org/apps')}
                      >
                        my.telegram.org
                      </button>
                      .
                    </small>
                  </>
                )}
                <label>
                  Номер телефона
                  <div className="input">
                    <Phone />
                    <input
                      autoFocus
                      type="tel"
                      placeholder="+7 900 000-00-00"
                      value={phone}
                      onChange={(e) => setPhone(e.target.value)}
                      maxLength={25}
                    />
                  </div>
                </label>
                <button
                  className="primary"
                  disabled={busy || need || phone.replace(/\D/g, '').length < 7}
                >
                  {busy ? (
                    <Spin />
                  ) : (
                    <>
                      Продолжить <ArrowRight />
                    </>
                  )}
                </button>
                <div className="or">или</div>
                <button
                  className="ghost"
                  type="button"
                  disabled={busy || need}
                  onClick={() => run('begin', { method: 'qr' })}
                >
                  <QrCode />
                  Войти по QR-коду
                </button>
              </>
            ) : (
              <>
                {pair ? (
                  <>
                    <p>
                      В WhatsApp на телефоне выберите «Связанные устройства», затем «Привязать устройство»
                      и вход по номеру телефона.
                    </p>
                    <div className="pair">{pair}</div>
                    <p>Введите этот код в WhatsApp и дождитесь подключения.</p>
                  </>
                ) : auth.qr ? (
                  <>
                    <p>Отсканируйте код в разделе устройств приложения {source}.</p>
                    {qr && <img className="qr" src={qr} alt="QR-код входа" />}
                  </>
                ) : step === 'max-verify' ? (
                  <>
                    <p>Завершите проверку, чтобы получить код.</p>
                    <button
                      type="button"
                      className="primary"
                      disabled={busy}
                      onClick={() => run('verify')}
                    >
                      {busy ? (
                        <Spin />
                      ) : (
                        <>
                          <ShieldCheck />
                          Открыть проверку
                        </>
                      )}
                    </button>
                  </>
                ) : field || pass ? (
                  <>
                    <p>
                      {pass
                        ? 'Введите пароль своего аккаунта.'
                        : step === 'email'
                          ? 'Укажите адрес электронной почты.'
                          : 'Введите код подтверждения для ' + source + '.'}
                    </p>
                    <div className="input">
                      <KeyRound />
                      <input
                        key={step}
                        autoFocus
                        autoComplete="off"
                        type={pass && !reveal ? 'password' : 'text'}
                        placeholder={field?.label || 'Пароль'}
                        value={value}
                        onChange={(e) => setValue(e.target.value)}
                      />
                      {pass && (
                        <Button
                          title={reveal ? 'Скрыть' : 'Показать пароль'}
                          onClick={() => show(!reveal)}
                        >
                          {reveal ? <EyeOff /> : <Eye />}
                        </Button>
                      )}
                    </div>
                    <button className="primary" disabled={!value || busy}>
                      {busy ? <Spin /> : 'Подтвердить'}
                    </button>
                  </>
                ) : (
                  <div className="center">
                    {waiting ? (
                      <Spin />
                    ) : (
                      <button className="ghost" type="button" onClick={() => run('poll')}>
                        Проверить подключение
                      </button>
                    )}
                  </div>
                )}
                <button type="button" className="link" disabled={busy} onClick={() => reset()}>
                  <ChevronLeft />
                  Другой способ входа
                </button>
              </>
            )}
            {error && (
              <div role="alert" className="error">
                {error}
              </div>
            )}
          </form>
        </div>
        <footer>
          <LockKeyhole />
          Ключи аккаунтов защищены вашим профилем Windows
        </footer>
      </section>
    </section>
  )
}

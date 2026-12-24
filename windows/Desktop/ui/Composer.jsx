import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import {
  ArrowUp,
  Mic,
  Paperclip,
  Smile,
  Square,
  Trash2,
  X,
  Reply,
  Pencil,
  FileText,
  Play,
} from 'lucide-react'
import Recorder from 'opus-recorder'
import { Button, Spin, sdk, errorText, toast, duration } from './shared'
import { base64 } from './Media'
const fileKind = (name) =>
  /\.(jpe?g|png)$/i.test(name)
    ? 'photo'
    : /\.mp4$/i.test(name)
      ? 'video'
      : /\.(m4a|mp3|wav|ogg)$/i.test(name)
        ? 'audio'
        : 'document'
export function Composer({ p, c, settings, context, setContext, onSent, drop }) {
  const [text, set] = useState(''),
    [file, attach] = useState(null),
    [busy, wait] = useState(false),
    [emoji, smile] = useState(false),
    [recording, record] = useState(false),
    [sec, tick] = useState(0),
    [err, error] = useState(''),
    [preview, url] = useState('')
  const area = useRef(),
    picker = useRef(),
    dirty = useRef(false),
    draft = useRef(''),
    rec = useRef(null),
    live = useRef(true),
    sending = useRef(false),
    start = useRef(0)
  const edit = context?.edit,
    reply = context?.reply
  const call = (op, input = {}) => sdk(p.slot, op, { key: c.key, ...input })
  function change(v) {
    set(v)
    if (!edit) {
      dirty.current = true
      draft.current = v
    }
  }
  useEffect(() => {
    call('draft')
      .then((r) => {
        if (!dirty.current && live.current) set((draft.current = r?.text || ''))
      })
      .catch(() => {})
    return () => {
      live.current = false
      if (rec.current) {
        rec.current.ondataavailable = () => {}
        rec.current.close()
      }
      if (dirty.current && !sending.current) call('saveDraft', { text: draft.current }).catch(() => {})
    }
  }, [])
  useEffect(() => {
    if (!dirty.current || edit || busy) return
    const t = setTimeout(() => call('saveDraft', { text: draft.current }).catch(() => {}), 450)
    return () => clearTimeout(t)
  }, [text, edit, busy])
  useEffect(() => {
    if (edit) {
      set(edit.body)
      attach(null)
    } else set(draft.current)
    area.current?.focus()
  }, [edit, reply])
  useLayoutEffect(() => {
    const a = area.current
    if (a) {
      a.style.height = 'auto'
      a.style.height = Math.min(146, a.scrollHeight) + 'px'
    }
  }, [text, recording])
  function select(f) {
    if (!f || recording || busy || edit) return
    if (!f.size || f.size > 24 * 1024 * 1024) return error('Выберите непустой файл до 24 МБ.')
    error('')
    attach({ blob: f, name: f.name, kind: fileKind(f.name) })
  }
  useEffect(() => {
    if (drop) select(drop)
  }, [drop])
  useEffect(() => {
    if (!file) {
      url('')
      return
    }
    const link = URL.createObjectURL(file.blob)
    url(link)
    return () => URL.revokeObjectURL(link)
  }, [file])
  async function send() {
    if (sending.current || (!text.trim() && !file) || recording) return
    sending.current = true
    wait(true)
    error('')
    smile(false)
    try {
      if (file)
        await call('upload', {
          name: file.name,
          kind: file.kind,
          base64: base64(new Uint8Array(await file.blob.arrayBuffer())),
          caption: text,
          duration: file.duration,
          reply: reply?.id,
        })
      else if (edit) await call('command', { request: { op: 'edit', id: edit.id, text } })
      else await call('send', { text, reply: reply?.id })
      if (!edit) {
        draft.current = ''
        dirty.current = false
        call('saveDraft', { text: '' }).catch(() => {})
      }
      set(draft.current)
      attach(null)
      setContext(null)
      onSent()
    } catch (e) {
      error(errorText(e) + ' Перед повтором проверьте историю.')
    } finally {
      sending.current = false
      wait(false)
      requestAnimationFrame(() => area.current?.focus())
    }
  }
  function stop(cancel) {
    const r = rec.current
    if (!r) return
    if (cancel) {
      r.ondataavailable = () => {}
      rec.current = null
      r.close()
      record(false)
      return
    }
    r.stop()
  }
  async function startRecording() {
    if (rec.current) return
    wait(true)
    error('')
    smile(false)
    try {
      const r = (rec.current = new Recorder({
        encoderPath: 'opus.js',
        numberOfChannels: 1,
        encoderSampleRate: 48000,
        encoderBitRate: 32000,
        streamPages: false,
      }))
      r.ondataavailable = (b) => {
        if (!live.current || r !== rec.current) return
        const seconds = Math.max(1, Math.ceil((Date.now() - start.current) / 1000))
        attach({
          name: 'Voice.ogg',
          blob: new Blob([b], { type: 'audio/ogg' }),
          kind: 'voice',
          duration: seconds,
        })
      }
      r.onstop = () => {
        r.close()
        rec.current = null
        record(false)
      }
      await r.start()
      if (!live.current) {
        r.close()
        return
      }
      start.current = Date.now()
      tick(0)
      record(true)
    } catch {
      rec.current?.close()
      rec.current = null
      error('Микрофон недоступен. Проверьте разрешение на запись в Windows.')
    } finally {
      wait(false)
    }
  }
  useEffect(() => {
    if (!recording) return
    const t = setInterval(() => {
      let n = Math.floor((Date.now() - start.current) / 1000)
      tick(n)
      if (n >= 90) {
        clearInterval(t)
        stop(false)
      }
    }, 250)
    return () => clearInterval(t)
  }, [recording])
  return (
    <div className="composer">
      {err && (
        <div className="inlineError">
          {err}
          <Button title="Убрать" onClick={() => error('')}>
            <X />
          </Button>
        </div>
      )}
      {(reply || edit) && (
        <div className="context row">
          {edit ? <Pencil /> : <Reply />}
          <div className="stretch">
            <strong>{edit ? 'Редактирование' : reply.author}</strong>
            <small className="clip">{(edit || reply).body}</small>
          </div>
          <Button title="Отмена" onClick={() => setContext(null)}>
            <X />
          </Button>
        </div>
      )}
      {file && (
        <div className="row context">
          {file.kind === 'photo' ? <img src={preview} alt="Фото" /> : <FileText />}
          <div className="stretch clip">
            {file.kind === 'voice' ? <audio src={preview} controls /> : file.name}
          </div>
          {file.kind !== 'voice' && fileKind(file.name) !== 'document' && (
            <label className="row">
              <input
                type="checkbox"
                checked={file.kind === 'document'}
                onChange={(e) =>
                  attach({ ...file, kind: e.target.checked ? 'document' : fileKind(file.name) })
                }
              />
              Как файл
            </label>
          )}
          <Button title="Убрать файл" disabled={busy} onClick={() => attach(null)}>
            <X />
          </Button>
        </div>
      )}
      <div className="compose">
        {recording ? (
          <>
            <Button title="Отменить запись" onClick={() => stop(true)}>
              <Trash2 />
            </Button>
            <span className="stretch recording">● &nbsp; Запись {duration(sec)}</span>
            <Button className="accent" title="Остановить и прослушать" onClick={() => stop(false)}>
              <Square fill="currentColor" />
            </Button>
          </>
        ) : (
          <>
            <input
              ref={picker}
              type="file"
              hidden
              onChange={(e) => {
                select(e.target.files[0])
                e.target.value = ''
              }}
            />
            <Button
              disabled={busy || !!edit}
              title="Прикрепить файл"
              onClick={() => picker.current.click()}
            >
              <Paperclip />
            </Button>
            <textarea
              rows={1}
              placeholder={file ? 'Подпись' : 'Сообщение'}
              aria-label="Сообщение"
              ref={area}
              readOnly={busy}
              value={text}
              maxLength={file ? 1024 : 4000}
              onChange={(e) => change(e.target.value)}
              onPaste={(e) => {
                if (e.clipboardData.files[0]) {
                  e.preventDefault()
                  select(e.clipboardData.files[0])
                }
              }}
              onKeyDown={(e) => {
                if (e.key === 'Escape') {
                  setContext(null)
                  smile(false)
                  attach(null)
                }
                if (
                  e.key === 'Enter' &&
                  !e.nativeEvent.isComposing &&
                  !e.shiftKey &&
                  (settings.enter || e.ctrlKey || e.metaKey)
                ) {
                  e.preventDefault()
                  send()
                }
              }}
            />
            <Button title="Эмодзи" disabled={busy} onClick={() => smile(!emoji)}>
              <Smile />
            </Button>
            {file || text.trim() || edit ? (
              <Button title="Отправить" className="accent" disabled={busy} onClick={send}>
                {busy ? <Spin /> : <ArrowUp />}
              </Button>
            ) : (
              <Button
                title="Записать голосовое"
                className="accent"
                disabled={busy}
                onClick={startRecording}
              >
                {busy ? <Spin /> : <Mic />}
              </Button>
            )}
          </>
        )}
      </div>
      {emoji && (
        <div className="emoji">
          {'😀 😊 😂 😅 🥰 😍 🤗 😉 😇 🥹 🧐 🤔 😢 😎 👍 👌 🤝 🙏 👋 ❤️ 🎉 🎂 🚀 🔥 💡 ✅ 🌹 💚'
            .split(' ')
            .map((s) => (
              <button
                key={s}
                onClick={() => {
                  const a = area.current
                  change(text.slice(0, a.selectionStart) + s + text.slice(a.selectionEnd))
                  smile(false)
                  a.focus()
                }}
              >
                {s}
              </button>
            ))}
        </div>
      )}
    </div>
  )
}

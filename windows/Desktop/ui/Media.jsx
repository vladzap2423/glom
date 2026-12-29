import { Viewer } from './Viewer'
import { useEffect, useRef, useState } from 'react'
import {
  ArrowDownToLine,
  Play,
  Pause,
  AudioLines,
  FileText,
  FileSpreadsheet,
  FileArchive,
  ChevronDown,
  ChevronUp,
  Image,
  Video,
  RefreshCw,
  X,
  Music2,
} from 'lucide-react'
import { invoke, sdk, subscribe, Button, Spin, duration, fail, errorText, Dialog } from './shared'
const jobs = new Map(),
  texts = new Map(),
  failed = new Map(),
  resetListeners = new Set()
let activeAudio,
  chain = Promise.resolve()
const download = (ref) =>
  sdk(ref.slot, 'download', { key: ref.key, id: ref.id, index: ref.index }).then((r) => {
    if (!r?.base64) throw Error('MEDIA_UNAVAILABLE')
    return r.base64
  })
export function bytes(b64) {
  return Uint8Array.from(atob(b64), (x) => x.charCodeAt(0))
}
export function base64(bytes) {
  let s = ''
  for (let i = 0; i < bytes.length; i += 32768) s += String.fromCharCode(...bytes.subarray(i, i + 32768))
  return btoa(s)
}
export async function speechWav(data) {
  const c = new OfflineAudioContext(1, 1, 16000)
  const buffer = await c.decodeAudioData(bytes(data).buffer)
  if (buffer.length > 1800 * 16000) throw Error('VOICE_TOO_LONG')
  const mix = new OfflineAudioContext(1, buffer.length, 16000)
  const source = mix.createBufferSource()
  source.buffer = buffer
  source.connect(mix.destination)
  source.start()
  const pcm = (await mix.startRendering()).getChannelData(0)
  const out = new Uint8Array(44 + pcm.length * 2),
    v = new DataView(out.buffer)
  const word = (i, s) => out.set(new TextEncoder().encode(s), i)
  word(0, 'RIFF')
  v.setUint32(4, out.length - 8, true)
  word(8, 'WAVEfmt ')
  v.setUint32(16, 16, true)
  v.setUint16(20, 1, true)
  v.setUint16(22, 1, true)
  v.setUint32(24, 16000, true)
  v.setUint32(28, 32000, true)
  v.setUint16(32, 2, true)
  v.setUint16(34, 16, true)
  word(36, 'data')
  v.setUint32(40, pcm.length * 2, true)
  pcm.forEach((s, i) => v.setInt16(44 + 2 * i, Math.round(Math.max(-1, Math.min(1, s)) * 32767), true))
  return out
}
const idFor = (r, lang) => JSON.stringify([r.slot, r.key, r.id, r.index, lang])
function rememberFailure(id, reason) {
  if (failed.size >= 256) failed.delete(failed.keys().next().value)
  failed.set(id, reason)
}
function transcribe(ref, language, manual = false) {
  const id = idFor(ref, language)
  if (texts.has(id)) return Promise.resolve(texts.get(id))
  if (manual) failed.delete(id)
  if (failed.has(id)) return Promise.reject(Error(failed.get(id)))
  if (!jobs.has(id)) {
    const controller = new AbortController()
    const { signal } = controller
    const cancelled = new Promise((_, reject) => {
      signal.onabort = () => reject(Error('CANCELLED'))
    })
    const run = chain.then(async () => {
      signal.throwIfAborted()
      const request = { ...ref, language }
      const cached = await invoke('voiceCache', request)
      signal.throwIfAborted()
      let text = cached.text
      if (!text) {
        const data = await download(ref)
        signal.throwIfAborted()
        const wav = await speechWav(data)
        signal.throwIfAborted()
        text = await invoke('transcript', { ...request, generation: cached.generation, wav })
      }
      signal.throwIfAborted()
      if (texts.size > 256) texts.delete(texts.keys().next().value)
      texts.set(id, text)
      return text
    })
    const task = Promise.race([run, cancelled])
      .catch((e) => {
        if (signal.aborted) throw Error('CANCELLED')
        rememberFailure(id, e.message)
        throw e
      })
      .finally(() => {
        if (jobs.get(id)?.controller === controller) jobs.delete(id)
      })
    chain = task.catch(() => {})
    jobs.set(id, { controller, task })
  }
  return jobs.get(id).task
}
function cancel(ref, language) {
  const id = idFor(ref, language)
  const job = jobs.get(id)
  if (!job) return
  jobs.delete(id)
  rememberFailure(id, 'CANCELLED')
  job.controller.abort()
  invoke('cancelTranscript', { ...ref, language }).catch(fail)
}
function resetTranscripts() {
  for (const job of jobs.values()) job.controller.abort()
  jobs.clear()
  chain = Promise.resolve()
  texts.clear()
  failed.clear()
  for (const reset of resetListeners) reset()
}
export function useIncoming(settings) {
  useEffect(
    () =>
      subscribe((event, r) => {
        if (event === 'voice' && settings?.automatic && !settings.lowPower) transcribe(r, settings.language).catch(() => {})
        if (event === 'clear') resetTranscripts()
      }),
    [settings]
  )
}
function Audio({ media, voice, refData, save, settings }) {
  const [state, set] = useState(''),
    [progress, seek] = useState(0),
    [total, time] = useState(media.duration || 0)
  const [expanded, toggle] = useState(false),
    [content, contentSet] = useState(''),
    [status, statusSet] = useState(''),
    [bars, wave] = useState(null)
  const audio = useRef(),
    running = useRef(true),
    attempt = useRef(0),
    container = useRef()
  function recognize(manual = false) {
    const current = ++attempt.current
    statusSet('pending')
    transcribe(refData, settings.language, manual)
      .then((t) => {
        if (running.current && current === attempt.current) {
          contentSet(t)
          statusSet('done')
        }
      })
      .catch((e) => {
        if (running.current && current === attempt.current)
          statusSet(e.message === 'CANCELLED' ? 'cancelled' : 'error')
      })
  }
  useEffect(() => {
    if (settings.lowPower || !settings.automatic || !voice || attempt.current) return
    const initialAttempt = attempt.current
    const observer = new IntersectionObserver(
      ([entry]) => {
        if (entry.isIntersecting && running.current && initialAttempt === attempt.current) {
          observer.disconnect()
          recognize()
        }
      },
      { rootMargin: '140px' }
    )
    observer.observe(container.current)
    return () => observer.disconnect()
  }, [settings.lowPower, settings.automatic, voice])
  useEffect(() => {
    running.current = true
    const reset = () => {
      attempt.current++
      contentSet('')
      statusSet('')
      toggle(false)
    }
    resetListeners.add(reset)
    return () => {
      resetListeners.delete(reset)
      attempt.current++
      running.current = false
      const a = audio.current
      if (a) {
        a.pause()
        a.src = ''
        if (activeAudio === a) activeAudio = null
      }
    }
  }, [])
  async function play() {
    try {
      if (!audio.current) {
        set('loading')
        const data = await download(refData)
        if (!running.current) return
        const a = (audio.current = new window.Audio(
          'data:audio/' +
            (media.mimeType?.includes('mpeg')
              ? 'mpeg'
              : media.mimeType?.includes('mp4')
                ? 'mp4'
                : 'ogg') +
            ';base64,' +
            data
        ))
        a.onloadedmetadata = () => {
          if (Number.isFinite(a.duration)) time(a.duration)
        }
        a.ontimeupdate = () => seek(a.currentTime)
        a.onended = () => {
          set('')
          seek(0)
        }
        a.onpause = () => set('')
        a.onplay = () => set('playing')
        a.onerror = () => {
          audio.current = null
          set('error')
        }
        if (voice) {
          const ctx = new OfflineAudioContext(1, 1, 8000)
          ctx
            .decodeAudioData(bytes(data).buffer)
            .then((b) => {
              const s = b.getChannelData(0),
                step = Math.max(1, Math.floor(s.length / 46))
              const peaks = Array.from({ length: 46 }, (_, i) => {
                let n = 0
                for (let j = i * step; j < (i + 1) * step && j < s.length; j += 4)
                  n = Math.max(n, Math.abs(s[j]))
                return n
              })
              const top = Math.max(0.001, ...peaks)
              wave(peaks.map((n) => Math.max(3, Math.round((n / top) * 25))))
            })
            .catch(() => {})
        }
      }
      const a = audio.current
      if (!a.paused) {
        a.pause()
        return
      }
      if (activeAudio && activeAudio !== a) activeAudio.pause()
      activeAudio = a
      await a.play()
    } catch {
      set('error')
    }
  }
  return (
    <div className="audio" ref={container} data-keep={state === 'playing' || state === 'loading' || expanded}>
      {!voice && <strong className="clip">{media.name || 'Аудиофайл'}</strong>}
      <div className="row">
        <Button
          className="accent"
          disabled={state === 'loading'}
          title={state === 'playing' ? 'Пауза' : 'Воспроизвести'}
          onClick={play}
        >
          {state === 'loading' ? (
            <Spin />
          ) : state === 'playing' ? (
            <Pause fill="currentColor" />
          ) : (
            <Play fill="currentColor" />
          )}
        </Button>
        <div className="track">
          <div className="wave">
            {bars ? (
              bars.map((h, i) => (
                <i key={i} style={{ height: h, opacity: i / 46 < progress / total ? 1 : 0.4 }} />
              ))
            ) : (
              <b style={{ width: 100 * (progress / total || 0) + '%' }} />
            )}
            <input
              aria-label="Позиция"
              type="range"
              min="0"
              max={total || 1}
              step=".05"
              value={progress}
              disabled={!audio.current}
              onChange={(e) => {
                audio.current.currentTime = +e.target.value
              }}
            />
          </div>
          <small>
            {progress > 0 ? duration(progress) + ' / ' : ''}
            {duration(total)}
          </small>
        </div>
        {voice && (
          <Button
            className={'trans ' + (content ? 'done' : '')}
            title={expanded ? 'Свернуть текст' : content ? 'Показать текст' : 'Распознать речь'}
            onClick={() => {
              toggle(!expanded)
              if (!expanded && !content && status !== 'pending') recognize(true)
            }}
          >
            {status === 'pending' ? <Spin /> : expanded ? <ChevronUp /> : <ChevronDown />}A
          </Button>
        )}
        {save}
      </div>
      {state === 'error' && (
        <small className="red">Запись недоступна. Попробуйте загрузить ещё раз.</small>
      )}
      {expanded && (
        <div className="speech">
          {content ||
            (status === 'pending' ? (
              <>
                Распознаём на компьютере…
                <button className="link" onClick={() => cancel(refData, settings.language)}>
                  <X />
                  Отменить
                </button>
              </>
            ) : (
              <>
                {status === 'cancelled' ? 'Распознавание отменено. ' : 'Не удалось распознать речь. '}
                <button className="link" onClick={() => recognize(true)}>
                  <RefreshCw />
                  Повторить распознавание
                </button>
              </>
            ))}
        </div>
      )}
    </div>
  )
}
function size(n) {
  return n ? (n >= 1048576 ? (n / 1048576).toFixed(1) + ' МБ' : Math.ceil(n / 1024) + ' КБ') : ''
}
export function Media({ m, file, index, p, settings }) {
  const [data, set] = useState(null),
    [busy, wait] = useState(false),
    [error, err] = useState(false),
    [large, zoom] = useState(false),
    [saving, saveBusy] = useState(false)
  const ref = useRef(null)
  const { kind, name } = file,
    photo = ['photo', 'image', 'sticker'].includes(kind),
    video = ['video', 'animation'].includes(kind)
  const refData = { key: m.key, slot: p.slot, id: m.id, index: file.index ?? index }
  const fileIcon = /\.(xlsx?|csv)$/i.test(name) ? (
    <FileSpreadsheet />
  ) : /\.(zip|7z|rar)$/i.test(name) ? (
    <FileArchive />
  ) : (
    <FileText />
  )
  const named = name && !/^вложение-?\d*/i.test(name)
  let title = named
    ? name
    : photo
      ? 'Фотография'
      : video
        ? 'Видео'
        : kind === 'voice'
          ? 'Голосовое'
          : 'Файл'
  if (!/\.[a-z0-9]{1,6}$/i.test(title)) {
    const fmt =
      {
        'image/webp': 'webp',
        'image/jpeg': 'jpg',
        'image/png': 'png',
        'video/mp4': 'mp4',
        'audio/ogg': 'ogg',
        'audio/mpeg': 'mp3',
        'application/pdf': 'pdf',
      }[file.mimeType] || (photo ? 'jpg' : video ? 'mp4' : kind === 'voice' ? 'ogg' : '')
    if (fmt) title += '.' + fmt
  }
  const save = (
    <Button
      className="save"
      title="Сохранить как…"
      disabled={saving}
      onClick={async () => {
        saveBusy(true)
        try {
          await invoke('save', { ...refData, name: title })
        } catch (e) {
          fail(e)
        } finally {
          saveBusy(false)
        }
      }}
    >
      {saving ? <Spin /> : <ArrowDownToLine />}
    </Button>
  )
  const [aspect, ratio] = useState(0),
    [broken, previewError] = useState(false),
    [seconds, setSeconds] = useState(0)
  useEffect(
    () => () => {
      if (data?.startsWith('blob:')) URL.revokeObjectURL(data)
    },
    [data]
  )
  async function load(open = false) {
    if (data || busy) return
    wait(true)
    err(false)
    try {
      const b = await download(refData)
      const mime = photo
        ? b.startsWith('iVBOR')
          ? 'image/png'
          : b.startsWith('UklG')
            ? 'image/webp'
            : b.startsWith('R0lG')
              ? 'image/gif'
              : 'image/jpeg'
        : 'video/mp4'
      if (video) {
        const raw = Uint8Array.fromBase64 ? Uint8Array.fromBase64(b) : bytes(b)
        const type = raw[0] === 0x1a && raw[1] === 0x45 ? 'video/webm' : mime
        set(URL.createObjectURL(new Blob([raw], { type })))
      } else set('data:' + mime + ';base64,' + b)
      if (open) zoom(true)
    } catch {
      err(true)
    } finally {
      wait(false)
    }
  }
  useEffect(() => {
    if (
      (!photo && !(video && file.size > 0 && file.size <= 5 * 1024 * 1024)) ||
      settings.lowPower ||
      !settings.autoPhoto ||
      data
    )
      return
    const ob = new IntersectionObserver(
      ([entry]) => {
        if (entry.isIntersecting) {
          ob.disconnect()
          load()
        }
      },
      { rootMargin: '200px' }
    )
    ob.observe(ref.current)
    return () => ob.disconnect()
  }, [settings.autoPhoto, settings.lowPower, p.connected])
  if (['voice', 'audio'].includes(kind))
    return (
      <Audio
        key={idFor(refData, settings.language) + settings.automatic}
        voice={kind === 'voice'}
        {...{ media: file, refData, save, settings }}
      />
    )
  if (photo || video)
    return (
      <div
        className="photo" data-keep={large || saving}
        ref={ref}
        style={
          aspect ? { width: 'min(380px, ' + 51 * aspect + 'vh, ' + 450 * aspect + 'px)' } : undefined
        }
      >
        {data ? (
          photo ? (
            <button onClick={() => zoom(true)} title="Открыть фотографию">
              <img
                alt={title}
                onLoad={(e) => ratio(e.target.naturalWidth / e.target.naturalHeight)}
                src={data}
                onError={() => {
                  err(true)
                  set(null)
                }}
              />
            </button>
          ) : (
            <button className="videoPreview" title="Открыть видео" onClick={() => zoom(true)}>
              {broken ? (
                <Video size={36} />
              ) : (
                <video
                  onError={() => previewError(true)}
                  muted
                  playsInline
                  src={data}
                  preload="auto"
                  onLoadedMetadata={(e) => {
                    const el = e.currentTarget
                    if (el.videoHeight) ratio(el.videoWidth / el.videoHeight)
                    if (Number.isFinite(el.duration) && el.duration > 0) {
                      setSeconds(Math.round(el.duration))
                      el.currentTime = Math.min(0.5, el.duration / 3)
                    }
                  }}
                />
              )}
              <span>
                <Play size={22} />
                {broken ? 'Открыть видео' : duration(seconds || file.duration || 0)}
              </span>
            </button>
          )
        ) : (
          <button className="placeholder" onClick={() => load(true)} disabled={busy}>
            {busy ? (
              <Spin />
            ) : error ? (
              <>
                <RefreshCw />
                Повторить
              </>
            ) : video ? (
              <>
                <Video />
                Смотреть {duration(file.duration || 0)}
              </>
            ) : (
              <>
                <Image />
                Показать фото
              </>
            )}
          </button>
        )}
        {save}
        {large && <Viewer src={data} title={title} video={video} close={() => zoom(false)} save={save} />}
      </div>
    )
  return (
    <div className="document row">
      <span>{fileIcon}</span>
      <div className="stretch">
        <strong>{title}</strong>
        <small>{size(file.size) || 'Документ'}</small>
      </div>
      {save}
    </div>
  )
}

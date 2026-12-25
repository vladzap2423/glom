import { useEffect, useRef, useState } from 'react'
import { createPortal } from 'react-dom'
import { Minus, Plus, Maximize, Minimize, X, RotateCcw, Play, ArrowDownToLine } from 'lucide-react'
const ipc = async (name, value) => {
  const reply = await window.pingvela.invoke(name, value)
  if (reply.error) throw Error(reply.error)
  return reply.result
}
export function FullViewer() {
  const [data, set] = useState(null)
  useEffect(() => {
    let url
    ipc('viewerData')
      .then((d) => {
        if (d.video) {
          url = URL.createObjectURL(new Blob([d.bytes], { type: d.mime }))
          d.src = url
          delete d.bytes
        }
        set(d)
      })
      .catch(() => window.close())
    return () => {
      if (url) URL.revokeObjectURL(url)
    }
  }, [])
  return data ? <Viewer {...data} full={true} /> : null
}
export function Viewer({ src, title, video = false, close, save, full = false, playback, canSave }) {
  const ref = useRef(),
    drag = useRef(),
    media = useRef()
  const [scale, zoom] = useState(1),
    [pos, move] = useState([0, 0]),
    [blocked, block] = useState(false),
    [busy, wait] = useState(false)
  const [failed, error] = useState(false)
  const reset = () => {
    zoom(1)
    move([0, 0])
  }
  const adjust = (n) => {
    zoom((v) => Math.max(1, Math.min(6, v + n)))
    move([0, 0])
  }
  const pending = useRef(false)
  const snapshot = () => {
    const v = media.current
    return video && v
      ? {
          time: v.currentTime,
          playing: !v.paused && !v.ended,
          volume: v.volume,
          muted: v.muted,
          rate: v.playbackRate,
        }
      : null
  }
  function play(v) {
    block(false)
    v.play().catch((e) => {
      if (e.name !== 'AbortError' && v.isConnected) block(true)
    })
  }
  function restore(v, state) {
    if (!v || !video) return
    if (state) {
      v.currentTime = state.time
      v.volume = state.volume
      v.muted = state.muted
      v.playbackRate = state.rate
    }
    if (!state || state.playing) play(v)
  }
  function leave(action) {
    if (!full) {
      close()
      return
    }
    ipc('viewerExit', { action, playback: snapshot() }).catch(() => window.close())
  }
  async function expand() {
    if (full) return leave('return')
    if (pending.current) return
    pending.current = true
    wait(true)
    const previous = snapshot()
    if (video) media.current?.pause()
    try {
      const data = { title, video, canSave: !!save, playback: previous }
      if (video) {
        const blob = await (await fetch(src)).blob()
        data.mime = blob.type
        data.bytes = new Uint8Array(await blob.arrayBuffer())
      } else data.src = src
      if (!ref.current) return
      const result = await ipc('viewerOpen', data)
      if (!ref.current) return
      if (result?.action === 'close') return close()
      if (result?.action === 'save') save?.props.onClick()
      restore(media.current, result?.playback || previous)
    } catch {
      restore(media.current, previous)
      window.dispatchEvent(new CustomEvent('notice', { detail: 'Не удалось открыть полный экран' }))
    } finally {
      pending.current = false
      wait(false)
    }
  }
  useEffect(() => {
    const d = ref.current
    d.showModal()
    return () => {
      if (pending.current) ipc('viewerDismiss').catch(() => {})
      d.close()
    }
  }, [])
  const fail = () => error(true)
  const style = { transform: 'translate(' + pos[0] + 'px,' + pos[1] + 'px) scale(' + scale + ')' }
  const key = (e) => {
    if (e.key === 'F11') {
      e.stopPropagation()
      e.preventDefault()
      expand()
      return
    }
    if (e.key === 'Escape') {
      e.stopPropagation()
      e.preventDefault()
      leave('return')
    }
    if (e.key === '+' || e.key === '=') adjust(0.5)
    if (e.key === '-') adjust(-0.5)
    if (e.key === '0') reset()
  }
  return createPortal(
    <dialog
      className={'viewer' + (full ? ' fullscreenMedia' : '')}
      ref={ref}
      aria-label={title}
      onCancel={(e) => {
        e.preventDefault()
        leave('return')
      }}
      onKeyDown={key}
      onContextMenu={(e) => e.stopPropagation()}
      onDoubleClick={(e) => e.stopPropagation()}
      onClick={(e) => {
        e.stopPropagation()
        if (e.target === ref.current) leave('close')
      }}
    >
      <div
        className="viewerStage"
        onClick={(e) => {
          if (e.target === e.currentTarget) leave('close')
        }}
        onWheel={(e) => {
          e.stopPropagation()
          adjust(e.deltaY < 0 ? 0.25 : -0.25)
        }}
        onPointerDown={(e) => {
          if (scale <= 1 || e.button !== 0 || e.target !== media.current) return
          if (video && e.clientY > e.target.getBoundingClientRect().bottom - 55) return
          drag.current = [e.clientX - pos[0], e.clientY - pos[1]]
          e.currentTarget.setPointerCapture(e.pointerId)
        }}
        onPointerMove={(e) => {
          if (!drag.current || !media.current) return
          const rect = media.current.getBoundingClientRect()
          const bound = (v, size) => Math.max(-size / 2, Math.min(size / 2, v))
          move([
            bound(e.clientX - drag.current[0], rect.width),
            bound(e.clientY - drag.current[1], rect.height),
          ])
        }}
        onLostPointerCapture={() => (drag.current = null)}
        onPointerUp={() => (drag.current = null)}
      >
        {failed ? (
          <span>
            {video
              ? 'Не удалось воспроизвести видео. Сохраните файл и откройте его в видеоплеере.'
              : 'Не удалось открыть фото'}
          </span>
        ) : video ? (
          <>
            <video
              ref={media}
              style={style}
              src={src}
              controls
              playsInline
              controlsList="nofullscreen nodownload"
              onDoubleClick={(e) => {
                e.preventDefault()
                e.stopPropagation()
                expand()
              }}
              disablePictureInPicture
              onLoadedMetadata={(e) => restore(e.currentTarget, playback)}
              onPlaying={() => block(false)}
              onError={fail}
            />
            {blocked && (
              <button className="viewerPlay" onClick={() => play(media.current)}>
                <Play />
                Воспроизвести
              </button>
            )}
          </>
        ) : (
          <img
            ref={media}
            draggable={false}
            style={{ ...style, cursor: scale > 1 ? 'grab' : 'zoom-in' }}
            onLoad={(e) => {
              if (full) {
                const img = e.currentTarget
                img.style.width = 'min(100vw, ' + (100 * img.naturalWidth) / img.naturalHeight + 'vh)'
              }
            }}
            alt={title}
            src={src}
            onError={fail}
            onDoubleClick={() => (scale > 1 ? reset() : adjust(1))}
          />
        )}
      </div>
      <div className="viewerTools">
        <button title="Уменьшить" disabled={scale <= 1} onClick={() => adjust(-0.5)}>
          <Minus />
        </button>
        <button title="Сбросить масштаб" onClick={reset}>
          {Math.round(scale * 100)}%<RotateCcw size={14} />
        </button>
        <button title="Увеличить" disabled={scale >= 6} onClick={() => adjust(0.5)}>
          <Plus />
        </button>
        {full && canSave ? (
          <button title="Сохранить как…" onClick={() => leave('save')}>
            <ArrowDownToLine />
          </button>
        ) : (
          save
        )}
        <button
          disabled={busy}
          title={full ? 'Выйти из полноэкранного режима' : 'На весь экран'}
          onClick={expand}
        >
          {full ? <Minimize /> : <Maximize />}
        </button>
        <button title="Закрыть просмотр" onClick={() => leave('close')}>
          <X />
        </button>
      </div>
    </dialog>,
    document.body
  )
}

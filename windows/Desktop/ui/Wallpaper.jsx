import { useState, useRef, useEffect } from 'react'
import './wallpaper.css'

// Reuse a single monochrome tile per style across chats, sizes and accent changes.
const tiles = new Map()
function tile(mode) {
  if (tiles.has(mode)) return tiles.get(mode)
  const w = 540,
    h = 420
  const canvas = document.createElement('canvas')
  canvas.width = w * 2
  canvas.height = h * 2
  const g = canvas.getContext('2d')
  g.scale(2, 2)
  let seed = 873
  const rand = () => (seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0) / 4294967296
  const quiet = mode === 'quiet',
    bright = mode === 'sparks'
  g.lineJoin = g.lineCap = 'round'
  const paths = [
    'M-14 3A14 14 0 0 1 14 3M-13 6A14 14 0 0 0 13 6M-14 -2C-42 6 -19 9 0 7S39 0 14 -2M-14 0Q0 4 14 0M-8 -7Q-4 -11 1 -11',
    'M-7 9Q-11 -7 0 -21Q11 -7 7 9ZM-8 0Q-16 5 -13 14L-7 9M8 0Q16 5 13 14L7 9M-4 12Q-3 18 0 21Q3 18 4 12M-6 -11H6M-3 -3a3 3 0 1 0 6 0a3 3 0 1 0 -6 0',
    'M-14 0A14 14 0 1 0 14 0A14 14 0 1 0 -14 0M-8 2A8 8 0 1 1 0 8H-4L-9 12ZM-4 0H4M0 0V3',
    'M-14 0Q-14 -12 -3 -12H4Q15 -12 15 -2V2Q15 11 4 11H-3L-10 16V10Q-14 9 -14 3ZM-8 0V2M-4 -3V5M0 -6V7M4 -2V4M8 0V2',
    'M-19 6L-7 17L15 -13M-6 7L4 17L24 -10',
    'M-13 -6Q-8 -12 0 -12T13 -6L14 3Q13 10 5 10H-5Q-13 10 -14 3ZM-8 -2Q-8 -6 -3 -6M-16 4Q-22 -8 -9 -15T14 -11Q21 -2 16 6Q10 19 -6 15Q-14 13 -16 4ZM-16 -5H-20V4H-16M16 -5H20V4H16M-11 13V18H11V13M-5 0V2M5 0V2M-2 4Q0 6 2 4',
    'M-15 0A15 15 0 1 1 15 0A15 15 0 1 1 -15 0M-14 -4C-8 -14 1 6 14 -5M-15 0C-6 -9 3 10 15 -1M-12 8C-5 0 1 14 13 7',
    'M-15 -4L17 -15L7 16L-2 6L-8 11V0ZM-8 0L17 -15L-2 6',
    'M6 -15A16 16 0 1 0 14 9A14 14 0 0 1 6 -15ZM9 -7Q9 -3 13 -3Q9 -3 9 1Q9 -3 5 -3Q9 -3 9 -7',
    'M-5 -9H5V9H-5ZM-5 -5H-21V5H-5M5 -5H21V5H5M-14 -5V5M14 -5V5M0 -9V-15M-3 -17H3M-7 12Q0 19 7 12M-9 15Q0 24 9 15',
    'M-21 8Q0 -17 11 -10C25 0 9 13 3 4Q0 1 3 -2ZM-12 5L-5 2M8 -5A4 4 0 1 0 8 3A4 4 0 1 0 8 -5',
    'M-18 -9L-4 7L4 -11L17 4M-20 -9a2 2 0 1 0 4 0a2 2 0 1 0 -4 0M-6 7a2 2 0 1 0 4 0a2 2 0 1 0 -4 0M2 -11a2 2 0 1 0 4 0a2 2 0 1 0 -4 0M15 4a2 2 0 1 0 4 0a2 2 0 1 0 -4 0',
  ].map((p) => new Path2D(p))
  const points = []
  const star = new Path2D('M0 -7Q1 -1 5 0Q1 1 0 7Q-1 1 -5 0Q-1 -1 0 -7Z')
  for (let pass = 0; pass < 3; pass++) {
    const gap = quiet ? 91 : bright ? 74 : 58
    const n = (w * h) / (pass === 0 ? gap * gap : pass === 1 ? gap * gap * 0.62 : 720)
    for (let i = 0, tries = 0; i < n && tries < n * 20; tries++) {
      const x = rand() * w,
        y = rand() * h,
        s = 0.68 + 0.46 * rand(),
        r = pass === 0 ? 22 * s : pass === 1 ? 7 * s : 1
      if (x < r || y < r || x > w - r || y > h - r) continue
      if (
        points.some(
          ([a, b, z]) =>
            (x - a) ** 2 + (y - b) ** 2 < (r + z + (pass === 0 ? gap * 0.31 : pass === 1 ? 11 : 7)) ** 2
        )
      )
        continue
      points.push([x, y, r])
      const j = i % paths.length,
        shine = bright && pass === 1 && i % 5 === 0
      if (shine) {
        g.shadowColor = 'white'
        g.shadowBlur = 10
      }
      g.save()
      g.translate(x, y)
      g.scale(s, s)
      g.rotate(pass ? 0 : (rand() - 0.5) * 0.84 + (j === 1 ? 0.55 : j === 0 ? -0.3 : 0))
      g.strokeStyle = g.fillStyle = 'white'
      g.globalAlpha = shine ? 0.92 : (quiet ? 0.105 : bright ? 0.18 : 0.155) * (0.65 + 0.7 * rand())
      g.lineWidth = (pass === 0 ? 1.18 : 1) / s
      if (pass === 2) {
        g.beginPath()
        g.arc(0, 0, rand() * 1.1 + 0.5, 0, 7)
        g.fill()
      } else if (shine) g.fill(star)
      else g.stroke(pass ? star : paths[j])
      g.restore()
      g.shadowBlur = 0
      i++
    }
  }

  const mask = 'url(' + canvas.toDataURL() + ') 0 0 / ' + w + 'px ' + h + 'px repeat'
  tiles.set(mode, mask)
  return mask
}

export function AmbientPattern({ mode, intensity }) {
  if (!intensity || !['orbit', 'quiet', 'sparks'].includes(mode)) return null
  return (
    <div
      className="ambientPattern"
      aria-hidden="true"
      style={{ mask: tile(mode), opacity: intensity * 0.0042 }}
    />
  )
}

// Each SVG contains just the visible arc, keeping the large circle centre offscreen.
function playWave(layer) {
  const width = layer.clientWidth
  const spacing = Math.min(40, Math.max(25, width * 0.037))
  const distance = Math.max(width * 0.57, spacing * 6)
  const duration = 2450
  const rings = Array.from(layer.children, (arc, i) => {
    const start = -i * spacing
    const frame = (progress, opacity) => ({
      offset: progress,
      opacity,
      transform: 'translateX(' + (start + distance * progress) + 'px)',
    })
    const strength = 0.68 - i * 0.084
    return arc.animate([frame(0, 0), frame(0.28, strength), frame(0.62, strength * 0.76), frame(1, 0)], {
      duration,
      easing: 'cubic-bezier(.24,.48,.46,1)',
    })
  })
  return () => rings.forEach((a) => a.cancel())
}

const stars = [
  [12, 32],
  [56, 64],
  [83, 18],
  [36, 82],
  [73, 45],
  [45, 28],
  [20, 70],
  [63, 12],
  [51, 52],
  [86, 87],
  [28, 14],
  [68, 78],
]
export function Wallpaper({ mode, intensity, still, latest, outgoing }) {
  const ref = useRef(null)
  const twinkle = mode === 'sparks' && !still && intensity > 0
  useEffect(() => {
    if (!twinkle || !ref.current) return
    const dots = ref.current.parentElement.querySelectorAll('i')
    const reduced = matchMedia('(prefers-reduced-motion: reduce)')
    let index = 0,
      timer,
      animations = []
    function flash() {
      if (!document.hidden && !reduced.matches) {
        const chat = ref.current.closest('.chatSurface')
        const bubbles = chat
          ? Array.from(chat.querySelectorAll('.bubble'), (b) => b.getBoundingClientRect())
          : []
        animations = []
        for (let i = 0; i < dots.length && animations.length < 3; i++) {
          const dot = dots[index++ % dots.length]
          const r = dot.getBoundingClientRect()
          if (
            bubbles.some(
              (b) => r.left < b.right && r.right > b.left && r.top < b.bottom && r.bottom > b.top
            )
          )
            continue
          animations.push(
            dot.animate(
              [
                { opacity: 0.12, transform: 'scale(.7)' },
                { opacity: 1, transform: 'scale(1.45)', offset: 0.42 },
                { opacity: 0.12, transform: 'scale(.7)' },
              ],
              { duration: 1850, delay: animations.length * 220, easing: 'ease-in-out' }
            )
          )
        }
      }
      timer = setTimeout(flash, 4200)
    }
    flash()
    return () => {
      clearTimeout(timer)
      animations.forEach((a) => a.cancel())
    }
  }, [twinkle])
  const previous = useRef(latest)
  useEffect(() => {
    const before = previous.current
    previous.current = latest
    if (
      !before ||
      !latest ||
      latest === before ||
      !ref.current ||
      still ||
      matchMedia('(prefers-reduced-motion: reduce)').matches
    )
      return
    return playWave(ref.current)
  }, [latest, still])
  if (!intensity || !['orbit', 'quiet', 'sparks'].includes(mode)) return null
  return (
    <div className="wallpaper" aria-hidden="true" style={{ opacity: Math.min(1, intensity / 50) }}>
      <div style={{ mask: tile(mode), opacity: Math.max(0.5, intensity / 100) }} />
      {mode === 'sparks' && !still && (
        <>
          {stars.map(([x, y], i) => (
            <i key={i} style={{ left: x + '%', top: y + '%' }}>
              ✦
            </i>
          ))}
          <span ref={ref} className={outgoing ? 'waveRight' : 'waveLeft'}>
            {Array.from({ length: 6 }, (_, i) => (
              <svg key={i} viewBox="0 0 160 720" preserveAspectRatio="none">
                <path d="M 28 -12 Q 243 360 28 732" vectorEffect="non-scaling-stroke" />
              </svg>
            ))}
          </span>
        </>
      )}
    </div>
  )
}

export function WallpaperSample({ settings, set }) {
  const [amount, change] = useState(settings.wallIntensity)
  const pending = useRef(null)
  function commit() {
    if (!pending.current) return
    clearTimeout(pending.current.timer)
    set('wallIntensity', pending.current.value)
    pending.current = null
  }
  useEffect(() => () => commit(), [])
  return (
    <>
      <div className="wallSample">
        <Wallpaper mode={settings.wallpaper} intensity={amount} still={settings.lowPower} />
      </div>
      <label className="setting wallIntensity">
        Интенсивность
        <input
          type="range"
          min="0"
          max="100"
          value={amount}
          aria-label="Интенсивность фона"
          onChange={(e) => {
            const value = +e.target.value
            change(value)
            clearTimeout(pending.current?.timer)
            pending.current = { value, timer: setTimeout(commit, 300) }
          }}
          onPointerUp={commit}
          onBlur={commit}
        />
        <output>{amount}%</output>
      </label>
    </>
  )
}

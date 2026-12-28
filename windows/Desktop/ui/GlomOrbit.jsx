import { useEffect, useMemo, useRef } from 'react'
import { subscribe } from './shared'
import artwork from './brand/glom.svg' with { type: 'text' }
import './brand/rings.css'

// Preserve the original folds and highlights by mapping each stop to a shade of the accent.
function logoUrl(accent) {
  const svg = !accent || accent === '#c1fa45' ? artwork : artwork.replace(/#[a-f0-9]{6}/gi, (stop) => {
    const [, green, blue] = stop.slice(1).match(/../g).map((part) => parseInt(part, 16))
    const light = Math.max(0, (blue - 56) / 170)
    const shade = Math.min(1, green / 252) ** 1.25
    return 'color-mix(in srgb, ' + accent + ' ' + (100 * shade * (1 - light)) + '%, ' +
      (light ? 'white' : 'black') + ')'
  })
  return 'data:image/svg+xml,' + encodeURIComponent(svg)
}

export function GlomOrbit({ slot, enabled, unread, accent }) {
  const logo = useMemo(() => logoUrl(accent), [accent])
  const orbit = useRef(null)
  useEffect(() => {
    if (!enabled) return
    const node = orbit.current
    const reduced = window.matchMedia('(prefers-reduced-motion: reduce)')
    let timer
    function reset() {
      clearTimeout(timer)
      timer = undefined
      node.classList.remove('pulse')
    }
    const unsubscribe = subscribe((event, payload) => {
      if (event !== 'messagePulse' || (slot != null && slot !== payload.slot)) return
      if (timer != null || document.hidden || reduced.matches) return
      node.classList.add('pulse')
      timer = setTimeout(reset, 2500)
    })
    document.addEventListener('visibilitychange', reset)
    reduced.addEventListener('change', reset)
    return () => {
      reset()
      unsubscribe()
      document.removeEventListener('visibilitychange', reset)
      reduced.removeEventListener('change', reset)
    }
  }, [enabled, slot])
  return (
    <div className="glom-orbit" data-unread={enabled && unread} ref={orbit} aria-hidden="true">
      {Array.from({ length: 6 }, (_, index) => (
        <i key={index} />
      ))}
      <img src={logo} alt="" draggable="false" />
    </div>
  )
}

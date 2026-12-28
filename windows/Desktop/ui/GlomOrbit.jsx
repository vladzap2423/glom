import { useEffect, useRef } from 'react'
import { subscribe } from './shared'
import logo from './brand/glom.svg'
import './brand/rings.css'

export function GlomOrbit({ slot, enabled, unread }) {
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

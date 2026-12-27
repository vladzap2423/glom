// Keep provider values free of visual separators.
export function validPhone(value) {
  return value.startsWith('+7') ? /^\+7\d{10}$/.test(value) : /^\+[1-9]\d{6,14}$/.test(value)
}
function display(value) {
  if (!value.startsWith('+7')) return value
  const digits = value.slice(2)
  let result = '+7'
  for (const [i, c] of [...digits].entries()) {
    result += (i === 0 || i === 3 ? ' ' : i === 6 || i === 8 ? '-' : '') + c
  }
  return result
}
function normalize(text) {
  const digits = text.replace(/\D/g, '')
  if (text.trimStart().startsWith('+')) return '+' + digits
  if (!digits) return ''
  if (/^[78]/.test(digits) && digits.length <= 11) return '+7' + digits.slice(1)
  return digits.length <= 10 ? '+7' + digits : '+' + digits
}
export function PhoneInput({ value, onValue, username = false, ...props }) {
  const shown = display(value)
  function change(e) {
    const input = e.currentTarget
    const raw = input.value
    if (username && raw.startsWith('@')) {
      onValue(raw)
      return
    }
    const cursor = input.selectionStart
    const right = raw.slice(cursor).replace(/\D/g, '').length
    let next = value === '+7' && raw === '+' ? '' : normalize(raw)
    if (
      next === value &&
      raw.length < shown.length &&
      e.nativeEvent.inputType === 'deleteContentBackward'
    ) {
      const at = next.length - right
      next = next.slice(0, at - 1) + next.slice(at)
    }
    const masked = display(next)
    let pos = masked.length
    for (let n = right; n > 0 && pos > 0;) {
      if (/\d/.test(masked[--pos])) n--
    }
    input.value = masked
    input.setSelectionRange(pos, pos)
    onValue(next)
  }
  return (
    <input
      {...props}
      type={username ? 'text' : 'tel'}
      maxLength={username ? 64 : 32}
      autoComplete="tel"
      placeholder="+7 900 000-00-00"
      value={shown}
      onChange={change}
    />
  )
}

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
  const raw = text.trim()
  if (!/^\+?[\d\s().\-–‑]*$/.test(raw)) return null
  const digits = raw.replace(/\D/g, '')
  if (raw.startsWith('+')) {
    if (digits.startsWith('0') || digits.length > (digits.startsWith('7') ? 11 : 15)) return null
    return '+' + digits
  }
  if (!digits) return ''
  const local = /^[78]/.test(digits) ? digits.slice(1) : digits
  return local.length <= 10 ? '+7' + local : null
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
    const { inputType, data } = e.nativeEvent
    let right = raw.slice(cursor).replace(/\D/g, '').length
    let next = normalize(raw)
    if (value === '+7' && raw === '+' && inputType === 'deleteContentBackward') next = ''
    // Editing the prefix alone must not reinterpret the remaining local digits as a foreign number.
    if (value.startsWith('+7') && value.length > 2 && right >= value.length - 2 && !raw.startsWith('+7'))
      next = null
    // Reject the edit as a whole. Truncation could silently select a different contact.
    if (next === null) {
      input.value = shown
      const start = Math.max(0, cursor - (data?.length ?? 0))
      input.setSelectionRange(start, start)
      if (inputType === 'insertFromPaste' || data?.length > 1) {
        input.setCustomValidity(
          'Проверьте номер. После +7 нужно 10 цифр. Для другой страны укажите код с +.'
        )
        input.reportValidity()
        input.setCustomValidity('')
      }
      return
    }
    // A separator was deleted. Remove the adjacent digit in the same direction.
    if (next === value && raw.length < shown.length && value.startsWith('+7')) {
      const at = next.length - right
      if (inputType === 'deleteContentBackward' && at > 2) next = next.slice(0, at - 1) + next.slice(at)
      if (inputType === 'deleteContentForward' && at < next.length) {
        next = next.slice(0, at) + next.slice(at + 1)
        right--
      }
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
      autoComplete="tel"
      placeholder="+7 900 000-00-00"
      value={shown}
      onChange={change}
    />
  )
}

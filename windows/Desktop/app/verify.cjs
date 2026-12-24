const { ipcRenderer } = require('electron')
window.addEventListener('message', (e) => {
  if (
    !e.isTrusted ||
    e.source !== window ||
    e.origin !== location.origin ||
    e.data?.type !== 'vk-sak-sdk'
  )
    return
  const t = e.data.params?.token,
    h = e.data.handler
  if (
    h === 'VKCaptchaGetResult' &&
    typeof t === 'string' &&
    t.length &&
    t.length <= 16384 &&
    !/\s/.test(t)
  )
    ipcRenderer.send('max-proof', t)
  if (['VKCaptchaCloseCaptcha', 'common: close'].includes(h)) ipcRenderer.send('max-proof', null)
})

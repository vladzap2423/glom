const { ipcRenderer } = require('electron')
window.addEventListener('DOMContentLoaded', () => {
  document.getElementById('close').addEventListener('click', () => window.close())
  document.getElementById('reload').addEventListener('click', () => ipcRenderer.send('max-reload'))
})
ipcRenderer.on('max-status', (_, message) => {
  document.querySelector('main').textContent = message
})

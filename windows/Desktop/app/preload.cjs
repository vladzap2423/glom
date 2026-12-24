const { contextBridge, ipcRenderer } = require('electron')
contextBridge.exposeInMainWorld('pingvela', {
  invoke: (name, payload) => ipcRenderer.invoke('pingvela', name, payload),
  subscribe: (callback) => {
    const handler = (_, name, payload) => callback(name, payload)
    ipcRenderer.on('state', handler)
    return () => ipcRenderer.removeListener('state', handler)
  },
})

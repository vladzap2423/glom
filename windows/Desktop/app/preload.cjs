const { contextBridge, ipcRenderer } = require('electron')
contextBridge.exposeInMainWorld('glom', {
  invoke: (name, payload) => ipcRenderer.invoke('glom', name, payload),
  subscribe: (callback) => {
    const handler = (_, name, payload) => callback(name, payload)
    ipcRenderer.on('state', handler)
    return () => ipcRenderer.removeListener('state', handler)
  },
})

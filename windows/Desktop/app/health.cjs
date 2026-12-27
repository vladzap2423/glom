// The installer starts this isolated probe before discarding the previous build.
const { app, ipcMain, BrowserWindow } = require('electron')
const path = require('node:path')
module.exports = function () {
  setTimeout(() => app.exit(2), 30000)
  app.disableHardwareAcceleration()
  app
    .whenReady()
    .then(async () => {
      require('./main.cjs')
      require('./component.cjs').verifyCore(process.resourcesPath)
      const w = new BrowserWindow({
        show: false,
        webPreferences: {
          preload: path.join(__dirname, 'preload.cjs'),
          sandbox: true,
          contextIsolation: true,
          nodeIntegration: false,
        },
      })
      ipcMain.handle('pingvela', (_, op) =>
        op === 'get'
          ? {
              result: {
                settings: require('./core.cjs').defaults,
                profiles: [],
                frame: {},
                agent: {},
                version: app.getVersion(),
              },
            }
          : {}
      )
      await w.loadFile(path.join(__dirname, '../out/ui/index.html'))
      for (let i = 0; i < 80; i++) {
        if (await w.webContents.executeJavaScript("!!document.querySelector('.login input')"))
          return app.exit(0)
        await new Promise((resolve) => setTimeout(resolve, 100))
      }
      app.exit(3)
    })
    .catch(() => app.exit(4))
}

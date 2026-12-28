'use strict'
const { app } = require('electron')

const installed = !app.isPackaged && process.argv.includes('--pv-installed')
if (!app.commandLine.hasSwitch('user-data-dir') && !process.argv.includes('--pv-health')) {
  const fs = require('node:fs')
  try {
    const dir = require('./profile.cjs')(app.getPath('appData'), app.isPackaged)
    fs.mkdirSync(dir, { recursive: true })
    app.setPath('userData', dir)
  } catch {
    require('electron').dialog.showErrorBox(
      'Glom',
      'Не удалось открыть папку профиля или найти хранилище аккаунтов. Проверьте доступ к профилю Windows. Данные не перезаписаны.'
    )
    app.exit(1)
    return
  }
}

let resources
if (installed) {
  try {
    const { prepareInstalled, cleanup } = require('../tools/installed.cjs')
    resources = prepareInstalled()
    app.once('quit', () => cleanup(resources))
  } catch (error) {
    console.error(error.message)
    require('electron').dialog.showErrorBox('Glom-dev', error.message)
    app.exit(1)
  }
}
if (app.isPackaged && process.argv.includes('--pv-health')) require('./health.cjs')()
else if (!installed || resources) require('./main.cjs').launch(resources)

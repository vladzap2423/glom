'use strict'
const { app } = require('electron')

const installed = !app.isPackaged && process.argv.includes('--pv-installed')
if (!app.isPackaged && (installed || !app.commandLine.hasSwitch('user-data-dir'))) {
  const profile = require('node:path').join(app.getPath('appData'), 'PingVela-dev')
  require('node:fs').mkdirSync(profile, { recursive: true, mode: 0o700 })
  app.setPath('userData', profile)
}

let resources
if (installed) {
  try {
    const { prepareInstalled, cleanup } = require('../tools/installed.cjs')
    resources = prepareInstalled()
    app.once('quit', () => cleanup(resources))
  } catch (error) {
    console.error(error.message)
    require('electron').dialog.showErrorBox('PingVela-dev', error.message)
    app.exit(1)
  }
}
if (app.isPackaged && process.argv.includes('--pv-health')) require('./health.cjs')()
else if (!installed || resources) require('./main.cjs').launch(resources)

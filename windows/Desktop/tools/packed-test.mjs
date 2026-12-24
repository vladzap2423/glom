import { _electron } from 'playwright-core'
import { mkdtemp, rm, realpath } from 'node:fs/promises'
import path from 'node:path'
import os from 'node:os'
import assert from 'node:assert/strict'
const dir = await mkdtemp(path.join(os.tmpdir(), 'pingvela-asar-'))
const exe = path.resolve('out/windows/resources/app.asar')
let app
try {
  app = await _electron.launch({ args: ['--user-data-dir=' + dir, exe], timeout: 10000 })
  app.on('console', (m) => {
    if (m.type() === 'error') console.error(m.text().slice(0, 200))
  })
  console.log(
    await app.evaluate(({ app }) => [
      app.getVersion(),
      app.getAppPath(),
      app.isReady(),
      app.getPath('userData'),
    ])
  )
  const win = await app.firstWindow({ timeout: 8000 })
  win.setDefaultTimeout(4000)
  assert.equal(await app.evaluate(({ app }) => app.getPath('userData')), await realpath(dir))
  assert.equal(
    await app.evaluate(({ app }) => app.getVersion()),
    process.env.npm_package_version || '0.9.27'
  )
  await win.locator('.login').waitFor()
  await win.emulateMedia({ colorScheme: 'dark' })
  await win.waitForTimeout(500)
  await win.screenshot({ path: (process.env.PV_TEST_OUT || 'out') + '/packaged.png', scale: 'css' })
  assert.equal(
    await win
      .locator('.services img')
      .evaluateAll((nodes) => nodes.filter((i) => i.naturalWidth > 0).length),
    3
  )
  await win.getByTitle('Настройки').click()
  await win.getByText('Система', { exact: true }).click()
  assert.match(await win.locator('.preferences section').innerText(), /Windows x64/)
  await win.getByTitle('Закрыть диалог').click()
  assert.equal(await win.evaluate(() => typeof window.require), 'undefined')
  assert.equal(await win.evaluate(() => typeof window.process), 'undefined')
  assert.equal(
    (await win.evaluate(() => window.pingvela.invoke('test-nonexistent'))).error,
    'INVALID_OPERATION'
  )
  console.log('PASS production ASAR boot, packaged UI, version, isolation, IPC')
} finally {
  await app?.close()
  await rm(dir, { recursive: true, force: true })
}

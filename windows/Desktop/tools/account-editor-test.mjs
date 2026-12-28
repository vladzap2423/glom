import { _electron } from 'playwright-core'
import { mkdtemp, rm } from 'node:fs/promises'
import path from 'node:path'
import os from 'node:os'
import assert from 'node:assert/strict'
const dir = await mkdtemp(path.join(os.tmpdir(), 'glom-test-'))
const app = await _electron.launch({
  args: [path.resolve('tests/fixture.cjs')],
  env: { ...process.env, PV_FIXTURE: 'chats', PV_UI_TEMP: dir, GLOM_CONTACTS: '1' },
})
try {
  const w = await app.firstWindow()
  w.setDefaultTimeout(5000)
  w.on('pageerror', (e) => console.log(e.message))
  await app.evaluate(({ BrowserWindow }) => {
    const win = BrowserWindow.getAllWindows()[0]
    win.setContentSize(1280, 800)
    win.focus()
  })
  const click = (s) => w.locator(s).first().click()
  const first = w.locator('.account').first()
  const toggle = () => first.locator('button[aria-expanded]').click()
  const input = first.locator('label input')
  const color = first.locator('.colors button').nth(3)
  await click('.rail [title="Настройки"]')
  await first.waitFor()
  assert.equal(await w.locator('.account label, .account .colors').count(), 0)
  assert.equal(await first.locator('button[aria-expanded] + [title="Удалить аккаунт с компьютера"]').count(), 1)
  await toggle()
  assert.equal(await w.locator('.account .colors').count(), 1)
  await color.click()
  await first.locator('.colors button:nth-child(4)[aria-pressed=true]').waitFor()
  await input.fill('Проверка имени')
  await toggle()
  assert.equal(await first.locator('input').count(), 0)
  await w.keyboard.press('Escape')
  await click('.rail [title="Настройки"]')
  await toggle()
  assert.equal(await input.inputValue(), 'Проверка имени')
  assert.equal(await color.getAttribute('aria-pressed'), 'true')
  console.log('PASS account editor placement, expand, collapse, saved name and color')
} finally {
  await app.close()
  await rm(dir, { recursive: true, force: true, maxRetries: 4 })
}

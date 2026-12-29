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

  const hidden = w.locator('.filters button').last()
  const count = async (n) =>
    w.waitForFunction((n) => +(document.querySelector('.hiddenCount')?.textContent || 0) === n, n)
  const action = async (target, label) => {
    await target.click({ button: 'right' })
    await w.locator('.menu button').filter({ hasText: label }).click()
  }
  await w.locator('.combinedAvatar').first().waitFor()
  await count(0)
  await action(
    w
      .locator('.chatRow')
      .filter({ has: w.locator('.combinedAvatar') })
      .first(),
    'Скрыть чат'
  )
  await hidden.click()
  await w.locator('.chatRow .combinedAvatar').waitFor()
  await count(0)
  await w.locator('.filters button').first().click()
  await action(w.locator('.chatRow').filter({ hasText: 'Олег Миронов' }), 'Скрыть чат')
  await count(3)
  await w.reload()
  await w.locator('.combinedAvatar').first().waitFor({ state: 'detached' })
  await count(3)
  await w.locator('.profile').first().click()
  await count(0)
  await w.locator('.profile').nth(2).click()
  await count(3)
  await w.locator('.rail [title="Все чаты"]').click()
  await count(3)
  await w.locator('.filters').screenshot({ path: 'out/hidden-count.png' })
  await hidden.click()
  await w.locator('.chatRow').filter({ hasText: 'Олег Миронов' }).click()
  await count(0)
  assert.equal(await w.locator('.hiddenCount').count(), 0)
  assert.equal(await w.locator('.chatRow').count(), 2)
  await action(w.locator('.chatRow').filter({ hasText: 'Олег Миронов' }), 'Вернуть в список')
  await action(w.locator('.chatRow').first(), 'Вернуть в список')
  await w.getByText('Нет скрытых чатов').waitFor()
  await count(0)
  await w.locator('.filters button').first().click()
  await w.locator('.chatRow .combinedAvatar').waitFor()
  console.log('PASS hide, counts, profiles, reload, restore merged chat')
} finally {
  await app.close()
  await rm(dir, { recursive: true, force: true, maxRetries: 4 })
}

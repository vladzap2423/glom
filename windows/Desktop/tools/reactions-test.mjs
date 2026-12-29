import { _electron } from 'playwright-core'
import { mkdtemp, rm } from 'node:fs/promises'
import path from 'node:path'
import os from 'node:os'
import assert from 'node:assert/strict'
const dir = await mkdtemp(path.join(os.tmpdir(), 'glom-test-'))
const app = await _electron.launch({
  args: [path.resolve('tests/fixture.cjs')],
  env: { ...process.env, PV_FIXTURE: 'chats', PV_UI_TEMP: dir, PV_TEST_CALLS: '1' },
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

  for (const index of [0, 1]) {
    await w.locator('.profile').nth(index).click()
    await w.locator('.chatRow').first().click()
    for (const selector of ['[data-id="107"] .callBubble', '[data-id="101"] .bubble']) {
      const bubble = w.locator(selector)
      await bubble.waitFor()
      for (const emoji of ['👍', '🔥']) {
        await bubble.click({ button: 'right' })
        await w.locator('.menu .reactions button').filter({ hasText: emoji }).click()
        await bubble.locator('.reactions button').filter({ hasText: emoji }).waitFor()
        assert.equal(await bubble.locator('.reactions button').count(), 1)
      }
      await w.locator('.chatRow').nth(1).click()
      await bubble.locator('.reactions button').waitFor({ state: 'hidden' })
      await w.locator('.chatRow').first().click()
      await bubble.locator('.reactions button').filter({ hasText: '🔥' }).waitFor()
    }
    console.log('PASS', index ? 'WhatsApp' : 'MAX', 'text and call reactions, replace and reopen')
  }
} finally {
  await app.close()
  await rm(dir, { recursive: true, force: true, maxRetries: 4 })
}

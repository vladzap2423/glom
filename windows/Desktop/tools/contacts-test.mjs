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
  const waitCount = (s, n) => w.waitForFunction(([s, n]) => document.querySelectorAll(s).length === n, [s, n])
  await waitCount('.chatRow', 8)
  assert.equal(await w.locator('.rail [title="Задачи"] + [title="Настройки"]').count(), 1)
  await click('.rail [title="Настройки"]')
  await w.getByText('Внешний вид', { exact: true }).click()
  const color = () =>
    w.locator('.app').evaluate((el) => getComputedStyle(el).getPropertyValue('--accent').trim().toLowerCase())
  assert.equal(await color(), '#c1fa45')
  for (const hex of ['#c099ff', '#c1fa45']) {
    await w
      .locator('.accentPalette button')
      .nth(hex === '#c1fa45' ? 0 : 4)
      .click()
    await w.waitForFunction(
      (value) => document.querySelector('.app').style.getPropertyValue('--accent') === value,
      hex
    )
    assert.equal(await color(), hex)
  }
  await w.keyboard.press('Escape')
  await click('.combinedAvatar')
  await waitCount('.line', 48)
  const route = () => w.locator('.channelIcon').getAttribute('title')
  assert.match(await route(), /MAX/)
  const identity = w.locator('.chatIdentity')
  assert.equal(await identity.locator('[title="Открыть фото контакта"]').count(), 0)
  await click('.chatHead .avatar')
  await w.locator('.personCard').waitFor()
  assert.ok((await w.locator('.personCard').boundingBox()).x > (await identity.boundingBox()).x)
  await click('[title="Закрыть карточку"]')
  const r = await identity.boundingBox()
  await identity.click({ position: { x: r.width - 3, y: 3 } })
  await w.locator('.personCard').waitFor()
  await w.keyboard.press('Escape')
  await click('[title="Поиск в переписке"]')
  await click('[title="Скрыть поиск"]')
  await click('[title="Меню чата"]')
  await w.locator('.menu').waitFor()
  await w.locator('.shield').click({ position: { x: 3, y: 3 } })
  assert.equal(await w.locator('.personCard').count(), 0)
  await click('.chatHead h3')
  await click('[title="Скопировать номер"]')
  await w.getByText('Номер скопирован', { exact: true }).waitFor()
  assert.equal(await app.evaluate(() => global.copied), '+12025550147')
  await w.screenshot({ path: 'out/contact-preview.png' })
  await click('.joinAction')
  await click('.personOption')
  await click('dialog .danger')
  await waitCount('.chatRow', 7)
  await waitCount('.line', 48)
  await click('.chatHead h3')
  await click('[title="Отделить Telegram"]')
  await click('dialog .danger')
  await waitCount('.chatRow', 8)
  await click('.combinedAvatar')
  await waitCount('.line', 48)
  await w.locator('.composer textarea').fill('черновик')
  await app.evaluate(() => {
    global.incomingTest = true
  })
  await w.getByText('Тест уведомления', { exact: true }).last().waitFor()
  assert.match(await route(), /MAX/)
  await w.locator('.composer textarea').fill('')
  await w.waitForFunction(() => document.querySelector('.channelIcon')?.title.startsWith('WhatsApp'))
  await click('.channelIcon')
  await w.locator('.channelOptions button').filter({ hasText: 'MAX' }).click()
  await w.locator('.composer textarea').fill('проверка')
  await click('[title="Отправить"]')
  await w.waitForTimeout(500)
  assert.deepEqual(await app.evaluate(() => global.calls.filter((x) => x[1] === 'send').map((x) => x[0])), [
    'Работа',
  ])
  await w.evaluate(() => document.activeElement.blur())
  await w.keyboard.press('Control+1')
  await waitCount('.chatRow', 3)
  await click('.chatRow')
  await waitCount('.line', 48)
  assert.equal(await w.locator('.channelIcon').count(), 0)
  console.log(
    'PASS contact card, copy, auto/manual links, detach, draft lock, incoming, manual routing and single account'
  )
} finally {
  await app.close()
  await rm(dir, { recursive: true, force: true, maxRetries: 4 })
}

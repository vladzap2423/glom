import { _electron } from 'playwright-core'
import { mkdtemp, rm } from 'node:fs/promises'
import path from 'node:path'
import os from 'node:os'
import assert from 'node:assert/strict'
const dir = await mkdtemp(path.join(os.tmpdir(), 'glom-test-'))
const app = await _electron.launch({
  args: [path.resolve('tests/fixture.cjs')],
  env: { ...process.env, PV_FIXTURE: 'chats', PV_UI_TEMP: dir, GLOM_SCROLL_TEST: 'normal' },
})
try {
  const w = await app.firstWindow()
  w.setDefaultTimeout(5000)
  w.on('pageerror', (e) => console.log(e.message))
  await app.evaluate(({ BrowserWindow }) => {
    const win = BrowserWindow.getAllWindows()[0]
    win.setContentSize(1280, 900)
    win.focus()
  })

  const rail = w.locator('.favoriteRail'),
    regular = w.locator('.chatList .chatRow'),
    grip = w.locator('.favoriteGrip')
  const count = async (n) =>
    w.waitForFunction((n) => document.querySelectorAll('.favoriteRail .chatRow').length === n, n)
  const point = async (el, dx = 30) => {
    const r = await el.boundingBox()
    return [r.x + dx, r.y + r.height / 2]
  }
  const hold = async (el) => {
    const [px, py] = await point(el)
    await w.mouse.move(px, py)
    await w.mouse.down()
    await w.mouse.move(px + 85, py - 15, { steps: 4 })
    await w.waitForTimeout(240)
    await w.locator('.favoriteGhost').waitFor()
  }
  const menu = async (el, name) => {
    await el.click({ button: 'right' })
    await w.locator('.menu button').filter({ hasText: name }).first().click()
    await w.mouse.move(650, 120)
  }
  const height = async (n) =>
    w.waitForFunction((n) => document.querySelector('.favoriteRail')?.offsetHeight === n * 69, n)
  await w.waitForFunction(() => document.querySelector('.chatList .windowRows')?.dataset.total === '240')
  await regular.first().click()
  const header = w.locator('.chatHead h3')
  await header.waitFor()
  const selected = await header.innerText()
  const title = await regular.nth(2).getAttribute('title')
  const top = (await regular.first().boundingBox()).y
  const [startX, startY] = await point(regular.nth(2))
  await w.mouse.move(startX, startY)
  await w.mouse.down()
  await w.mouse.move(startX, startY + 75)
  await w.waitForTimeout(280)
  assert.equal(await w.locator('.favoriteGhost').count(), 0)
  await w.mouse.up()
  await w.locator('.composer textarea').focus()
  await hold(regular.nth(2))
  assert.equal(await rail.locator('.favoritePreview .chatRow').getAttribute('title'), title)
  assert.ok((await regular.first().boundingBox()).y >= top + 69)
  const destination = await rail.boundingBox()
  await w.mouse.move(...(await point(rail)))
  await w.locator('.sidebar').screenshot({ path: 'out/first-pin.png' })
  await w.mouse.up()
  await w.locator('.favoritePreview').waitFor({ state: 'detached' })
  await count(1)
  await rail.locator('.chatRow').waitFor()
  assert.deepEqual(await rail.boundingBox(), destination)
  assert.equal(await header.innerText(), selected)
  await hold(regular.nth(1))
  assert.equal(await w.locator('.favoritePreview').count(), 0)
  await w.mouse.move(...(await point(rail)))
  await rail.locator('.favoritePreview').waitFor()
  await w.keyboard.press('Escape')
  await w.mouse.up()
  await count(1)
  await hold(regular.nth(1))
  await w.mouse.move(...(await point(rail)))
  const previewRow = rail.locator('.favoritePreview .chatRow')
  const previewTitle = await previewRow.getAttribute('title')
  const previewY = (await previewRow.boundingBox()).y
  await w.mouse.up()
  await count(2)
  await previewRow.waitFor({state:'detached'})
  const added = rail.locator('.chatRow').first()
  assert.equal(await added.getAttribute('title'), previewTitle)
  assert.equal((await added.boundingBox()).y, previewY)
  assert.equal(await header.innerText(), selected)
  for (let n = 3; n <= 6; n++) {
    await menu(regular.first(), 'Закрепить чат')
    await count(n)
  }
  await height(3)
  const pinned = rail.locator('.chatRow')
  const firstTitle = await pinned.first().getAttribute('title')
  const thirdTitle = await pinned.nth(2).getAttribute('title')
  await hold(pinned.nth(2))
  const bounds = await rail.boundingBox()
  await w.mouse.move(bounds.x + 64, bounds.y + 24)
  await rail.locator('.favoritePreview').waitFor()
  assert.equal(await w.locator('.favoriteGhost').evaluate(el=>getComputedStyle(el).opacity),'1')
  assert.ok(await w.locator('.favoriteGhost').isVisible())
  await w.locator('.sidebar').screenshot({ path: 'out/reorder.png' })
  await w.mouse.up()
  const checkFirst = (title) =>
    w.waitForFunction((title) => document.querySelector('.favoriteRail .chatRow')?.title === title, title)
  await checkFirst(thirdTitle)
  await w.mouse.move(650, 120)
  await w.reload()
  await count(6)
  await checkFirst(thirdTitle)
  await hold(pinned.first())
  await w.mouse.move(bounds.x + 60, bounds.y + 180)
  await w.mouse.up()
  await checkFirst(firstTitle)
  await menu(pinned.first(), 'По времени сообщений')
  await w.waitForFunction(
    async () =>
      !(await window.glom.invoke('get')).result.profiles.some((p) =>
        p.chats.some((c) => c.pref.favoriteRank != null)
      )
  )
  await height(3)
  await w.mouse.move(...(await point(grip)))
  await w.waitForTimeout(400)
  assert.equal((await rail.boundingBox()).height, 207)
  let [x, y] = await point(grip)
  await w.mouse.down()
  await w.mouse.move(x, y - 69, { steps: 5 })
  await w.mouse.up()
  await height(2)
  await rail.locator('.chatRow').first().hover()
  await height(6)
  await w.mouse.move(680, 100)
  await height(2)
  await w.locator('.favoriteLine button').click()
  await w.mouse.move(680, 100)
  await height(6)
  await w.waitForTimeout(550)
  await height(6)
  await w.locator('.favoriteLine button').click()
  await height(2)
  await menu(rail.locator('.chatRow').nth(1), 'Всегда первым')
  await rail.locator('.chatRow').first().locator('.lucide-star').waitFor()
  await hold(rail.locator('.chatRow').first())
  await w.mouse.move(...(await point(regular.first())))
  await w.mouse.up()
  await count(5)
  for (let n = 6; n <= 10; n++) {
    await menu(regular.first(), 'Закрепить чат')
    await count(n)
  }
  await menu(regular.first(), 'Закрепить чат')
  await w.getByText(/Максимум 10/).waitFor()
  await count(10)
  const profiles = await w.evaluate(async () => (await window.glom.invoke('get')).result.profiles)
  const chats = profiles.flatMap((p) => p.chats)
  const newestPin = chats.filter((c) => c.pref.pinned).sort((a, b) => a.lastTime - b.lastTime)[0]
  const newestOther = chats.filter((c) => !c.pref.pinned).at(-1)
  const before = await rail.locator('.chatRow').first().getAttribute('title')
  await regular.first().hover()
  newestPin.lastTime = Date.now() + 1000
  newestOther.lastTime = Date.now() + 2000
  newestPin.unread = 5
  newestOther.unread = 3
  await app.evaluate(
    ({ BrowserWindow }, p) => BrowserWindow.getAllWindows()[0].webContents.send('state', 'profiles', p),
    profiles
  )
  await w.getByText('5', { exact: true }).first().waitFor({ state: 'attached' })
  assert.equal(await rail.locator('.chatRow').first().getAttribute('title'), before)
  await w.mouse.move(650, 120)
  await w.waitForFunction(
    ([a, b]) =>
      document.querySelector('.favoriteRail .chatRow').title.startsWith(a + ' ·') &&
      document.querySelector('.chatList .chatRow').title.startsWith(b + ' ·'),
    [newestPin.title, newestOther.title]
  )
  await w.locator('.sidebar').screenshot({ path: 'out/favorites55.png' })
  await w.evaluate(() => window.glom.invoke('setting', { key: 'lowPower', value: true }))
  await rail.locator('.chatRow').first().hover()
  await w.waitForTimeout(400)
  assert.equal((await rail.boundingBox()).height, 138)
  assert.equal(await rail.evaluate((el) => getComputedStyle(el).overflowY), 'auto')
  await w.mouse.move(600, 180)
  await w.evaluate(() => window.glom.invoke('setting', { key: 'chatWidth', value: 'icons' }))
  await w.waitForTimeout(400)
  assert.equal((await rail.boundingBox()).height, 130)
  assert.equal(await w.locator('.conversationLists').evaluate((el) => el.scrollWidth - el.clientWidth), 0)
  await w.reload()
  await count(10)
  await w.waitForFunction(
    () => document.querySelector('.favoriteGrip')?.getAttribute('aria-valuenow') === '2'
  )
  await w.evaluate(() => window.glom.invoke('setting', { key: 'chatWidth', value: 'min' }))
  await w.waitForTimeout(400)
  await grip.press('Home')
  await height(1)
  await grip.press('End')
  await height(5)
  await grip.dblclick({ position: { x: 10, y: 12 } })
  await height(3)
  console.log('PASS hold, drop, Esc, menu, resize, hover, lock, priority, unpin, limit, low and icons')
} catch (e) {
  await (await app.firstWindow()).locator('.sidebar').screenshot({ path: 'out/debugfav.png' })
  throw e
} finally {
  await app.close()
  await rm(dir, { recursive: true, force: true, maxRetries: 4 })
}

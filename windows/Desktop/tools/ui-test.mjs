import component from '../app/component.cjs'
import { _electron } from 'playwright-core'
import { mkdtemp, rm, mkdir } from 'node:fs/promises'
import path from 'node:path'
import os from 'node:os'
import assert from 'node:assert/strict'
import { fileURLToPath } from 'node:url'
const { core } = component
const root = fileURLToPath(new URL('../', import.meta.url))
const output = process.env.PV_TEST_OUT || path.join(root, 'out/screenshots')
await mkdir(output, { recursive: true })
const failures = []
async function launch(name, fn, dir) {
  const flags = process.env.PV_VOICE_TEST_JFK
    ? [
        '--use-fake-device-for-media-stream',
        '--use-file-for-fake-audio-capture=' + process.env.PV_VOICE_TEST_JFK,
      ]
    : []
  const electron = await _electron.launch({
    args: [...flags, path.join(root, 'tests/fixture.cjs')],
    cwd: root,
    env: { ...process.env, PV_FIXTURE: name, PV_UI_TEMP: dir },
    timeout: 15000,
  })
  try {
    const w = await electron.firstWindow({ timeout: 8000 })
    await electron.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0].focus())
    w.setDefaultTimeout(4500)
    w.on('pageerror', (err) => failures.push(err.message))
    w.on('console', (m) => {
      if (m.type() === 'error') failures.push(m.text().slice(0, 200))
    })
    const shot = async (n) => {
      await w.waitForTimeout(330)
      await w.screenshot({ path: path.join(output, n + '.png'), scale: 'css' })
    }
    try {
      await fn(w, shot, electron)
    } catch (e) {
      if (name !== 'login') await shot('failed').catch(() => {})
      throw e
    }
  } finally {
    await electron.close()
  }
}
const tmp = () => mkdtemp(path.join(os.tmpdir(), 'glom-test-'))
if (process.argv.includes('--calls')) {
  const dir = await tmp()
  process.env.PV_TEST_CALLS = '1'
  try {
    await launch(
      'chats',
      async (w, shot) => {
        await w.locator('.chatList .chatRow').first().click()
        await w.locator('.callCard').first().waitFor()
        assert.equal(await w.locator('.callCard').count(), 5)
        assert.equal(await w.locator('.callCard .time').count(), 5)
        assert.equal(await w.locator('.callCard .delivery').count(), 2)
        await w.getByText('Видео · 6:40', { exact: true }).waitFor()
        await w.getByText('Отменённый вызов', { exact: true }).waitFor()
        await w.locator('.body').filter({ hasText: 'обсудим завтра' }).waitFor()
        await shot('calls-dark')
        await w.evaluate(() => window.glom.invoke('setting', { key: 'theme', value: 'light' }))
        await shot('calls-light')
        assert.deepEqual(failures, [])
        console.log('PASS call cards')
      },
      dir
    )
  } finally {
    await rm(dir, { recursive: true, force: true })
  }

  process.exit(0)
}
const a = await tmp(),
  b = await tmp()
try {
  await launch(
    'login',
    async (w, shot, app) => {
      await w.locator('.login').waitFor()
      await w.emulateMedia({ colorScheme: 'dark' })
      await shot('login')
      await w.getByText('WhatsApp', { exact: true }).click()
      const phone = w.locator('input[type=tel]')
      for (const value of ['9910000100', '89910000100', '79910000100', '+7 (991) 000-01-00']) {
        await phone.fill(value)
        assert.equal(await phone.inputValue(), '+7 991 000-01-00')
      }
      await phone.fill('')
      await phone.pressSequentially('8991000010')
      assert.ok(await w.getByText('Продолжить').isDisabled())
      await phone.press('0')
      assert.equal(await phone.inputValue(), '+7 991 000-01-00')
      await phone.pressSequentially('12345678901234')
      assert.equal(await phone.inputValue(), '+7 991 000-01-00')
      const select = (start, end = start) =>
        phone.evaluate((el, [a, b]) => el.setSelectionRange(a, b), [start, end])
      await select(1)
      await phone.press('Delete')
      assert.equal(await phone.inputValue(), '+7 991 000-01-00')
      await select(5)
      await phone.press('4')
      assert.equal(await phone.inputValue(), '+7 991 000-01-00')
      await select(7)
      await phone.press('Backspace')
      assert.equal(await phone.inputValue(), '+7 990 000-10-0')
      await phone.press('1')
      assert.equal(await phone.inputValue(), '+7 991 000-01-00')
      await select(10)
      await phone.press('Delete')
      assert.equal(await phone.inputValue(), '+7 991 000-10-0')
      await phone.press('0')
      assert.equal(await phone.inputValue(), '+7 991 000-01-00')
      await select(3, 6)
      await phone.pressSequentially('923')
      assert.equal(await phone.inputValue(), '+7 923 000-01-00')
      await phone.press('End')
      for (let i = 0; i < 11; i++) await phone.press('Backspace')
      assert.equal(await phone.inputValue(), '')
      for (const invalid of [
        '+7 182 546-79-879789765135165465',
        '899100001001',
        '99100001001',
        '+1234567890123456',
        '+091234567',
        '991abc0000100',
        '9910000100+79910000100',
      ]) {
        await phone.fill(invalid)
        assert.equal(await phone.inputValue(), '')
        assert.ok(await w.getByText('Продолжить').isDisabled())
      }
      await phone.pressSequentially('+1234567890123456')
      assert.equal(await phone.inputValue(), '+123456789012345')
      for (const number of ['79910000100', '9910000100', '+79910000100']) {
        await phone.fill('')
        await phone.pressSequentially(number)
        assert.equal(await phone.inputValue(), '+7 991 000-01-00')
      }
      console.log('PASS phone mask, overflow, international limits, selection and deletion')
      await w.getByText('Продолжить').click()
      await w.locator('.pair').waitFor()
      for (const replace of [false, true]) {
        await app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0].focus())
        const before = await app.evaluate(() => global.pairCopies)
        await w.getByText('Скопировать код').click()
        const copied = await app.evaluate(async (_, count) => {
          for (let i = 0; i < 100 && global.pairCopies === count; i++)
            await new Promise((resolve) => setTimeout(resolve, 20))
          return global.pairCopies === count + 1 && global.correctPair
        }, before)
        assert.equal(copied, true)
        assert.equal(await app.evaluate((_, value) => global.expirePair(value), replace), true)
      }
      await app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0].close())
      await w.waitForTimeout(2100)
      assert.equal(await app.evaluate(() => global.trayPoll), true)
      await app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0].show())
      await w.getByText('Другой способ входа').click()
      await w.getByText('Войти по QR-коду').click()
      await w.locator('img.qr').waitFor()
      await w.getByText('Другой способ входа').click()
      console.log('PASS WhatsApp phone pairing and switch to QR')
      await w.getByText('Telegram', { exact: true }).click()
      const id = w.getByPlaceholder('API ID')
      const hash = w.getByPlaceholder('API Hash')
      const qr = w.getByText('Войти по QR-коду')
      await id.fill('1')
      await hash.fill('a'.repeat(32))
      await qr.click()
      await w.getByRole('alert').filter({ hasText: 'fixture-initial' }).waitFor()
      await id.fill('2')
      await qr.click()
      await w.getByRole('alert').filter({ hasText: 'fixture-changed-id' }).waitFor()
      await hash.fill('b'.repeat(32))
      await qr.click()
      await w.getByRole('alert').filter({ hasText: 'fixture-changed-hash' }).waitFor()
      console.log('PASS Telegram retries with corrected API ID and hash')
      await w.getByText('MAX', { exact: true }).click()
      await w.getByText('Войти по QR-коду').click()
      await w.locator('img.qr').waitFor()
      await w.getByText('Другой способ входа').click()
      await w.locator('input[type=tel]').fill('+12025550100')
      await w.getByText('Продолжить').click()
      const code = w.getByPlaceholder('Код подтверждения')
      await code.fill('001')
      assert.ok(await w.getByText('Подтвердить').isDisabled())
      assert.ok(await w.getByText(/Запросить через/).isDisabled())
      await w.getByText('Запросить код повторно').click()
      await w.getByText(/Осталось запросов — 0/).waitFor()
      assert.deepEqual(await app.evaluate(() => [global.resends, global.recoveries]), [1, 1])
      await code.fill('0012')
      await w.getByText('Подтвердить').click()
      await w.getByPlaceholder('Пароль MAX').fill('fixture-rejected')
      await w.getByTitle('Показать пароль').click()
      assert.equal(await w.getByPlaceholder('Пароль MAX').getAttribute('type'), 'text')
      await w.getByText('Подтвердить').click()
      await w.getByText(/MAX_PASSWORD_INVALID/).waitFor()
      await w.getByPlaceholder('Пароль', { exact: true }).fill('fixture-success')
      await w.getByText('Подтвердить').click()
      await w.locator('.chatRow').first().waitFor()
      await w.getByTitle('Развернуть', { exact: true }).click()
      await w.getByTitle('Восстановить', { exact: true }).click()
      await w.getByTitle('Развернуть', { exact: true }).waitFor()
      await w.locator('[title="Закрыть"]').click()
      assert.equal(
        await app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0].isVisible()),
        false
      )
      console.log('PASS login and close to tray')
    },
    a
  )
  await launch(
    'chats',
    async (w, shot, app) => {
      await w.locator('.chatRow').nth(8).waitFor()
      await w.locator('.sideHead [title="Новый чат"]').click()
      const contactPhone = w.getByPlaceholder('+7 900 000-00-00')
      await contactPhone.fill('899100001001')
      assert.equal(await contactPhone.inputValue(), '')
      assert.ok(await w.getByText('Найти контакт').isDisabled())
      await contactPhone.fill('79910000100')
      await contactPhone.pressSequentially('456')
      assert.equal(await contactPhone.inputValue(), '+7 991 000-01-00')
      await w.getByText('Найти контакт').click()
      await w.getByText('Добавить контакт и открыть чат').waitFor()
      await contactPhone.fill('+1 (202) 555-0100')
      assert.ok(await w.getByText('Найти контакт').isEnabled())
      assert.equal(await contactPhone.inputValue(), '+12025550100')
      await w.getByTitle('Закрыть диалог').click()
      const badge = w.locator('.taskCount')
      assert.equal(await badge.innerText(), '1')
      await w.getByTitle('Задачи').click()
      await w.locator('.beaconPreview p').nth(5).waitFor()
      await w.locator('.taskHint').waitFor()
      await shot('tasks')
      assert.equal(await w.locator('.beaconPreview p').count(), 6)
      await w.getByText('На час', { exact: true }).click()
      await w.getByText('Позже · 1').click()
      assert.equal(await badge.count(), 0)
      await w.getByText('Готово', { exact: true }).click()
      await w.getByText('Готово · 1').click()
      await w.getByText('В фокус', { exact: true }).click()
      await w.getByTitle('Закрыть диалог').click()
      assert.ok(await app.evaluate(() => !global.calls.some((x) => x[1] === 'markRead')))
      await w.locator('.chatList .chatRow').last().click({ button: 'right' })
      await w.getByText('Добавить в задачи').click()
      const note = w.getByLabel('Заметка к задаче')
      await note.fill('Проверить заявку')
      assert.equal(await badge.innerText(), '2')
      await w.getByText('Выбрать дату').click()
      const date = w.getByLabel('Дата и время')
      await date.fill('2020-01-01T10:00')
      await w.getByText('Напомнить', { exact: true }).click()
      await w.getByText('Выберите дату и время в будущем.').waitFor()
      await date.fill('2099-12-24T11:30')
      await w.getByText('Напомнить', { exact: true }).click()
      await w.getByText('Позже · 1').click()
      assert.equal(await note.inputValue(), 'Проверить заявку')
      await w.locator('.taskTime').filter({ hasText: '11:30' }).waitFor()
      await shot('tasks-later')
      await w.getByTitle('Закрыть диалог').click()
      await w.evaluate(async () => {
        const { invoke } = window.glom
        await invoke('setting', { key: 'notify', value: true })
        const { profiles } = (await invoke('get')).result
        const { slot, key } = profiles.flatMap((p) => p.chats).find((c) => c.pref.beacon?.note)
        await invoke('pref', { slot, key, action: 'beacon', value: Date.now() + 1200 })
      })
      await app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0].close())
      for (let i = 0; i < 85 && !(await app.evaluate(() => !!global.mockNotice)); i++)
        await w.waitForTimeout(100)
      assert.ok(
        await app.evaluate(({ BrowserWindow }) => {
          const win = BrowserWindow.getAllWindows()[0]
          if (win.isVisible() || !global.mockNotice?.body.includes('Задачи')) return false
          global.mockNotice.emit('click')
          global.mockNotice = null
          return win.isVisible()
        })
      )
      assert.equal(await note.inputValue(), 'Проверить заявку')
      assert.equal(await badge.innerText(), '2')
      await w.getByTitle('Закрыть диалог').click()
      await w.evaluate(() => window.glom.invoke('setting', { key: 'notify', value: false }))
      assert.ok(await app.evaluate(() => !global.calls.some((x) => x[1] === 'markRead')))
      console.log('PASS tasks, badge, notes, custom deadline and reminder from tray')
      assert.equal(await w.locator('.profile .railCount').innerText(), '3')
      assert.equal(await w.locator('.rail [title="Архив"]').count(), 0)
      await app.evaluate(({ BrowserWindow }) =>
        BrowserWindow.getAllWindows()[0].webContents.send('state', 'release', {
          version: '1.2.3',
          percent: null,
        })
      )
      await w.getByTitle('Обновить до 1.2.3 и перезапустить').waitFor()
      const update = w.locator('.updateRail')
      const background = () => update.evaluate((el) => getComputedStyle(el).backgroundColor)
      assert.equal(await background(), 'rgba(0, 0, 0, 0)')
      assert.equal(await update.locator('svg').evaluate(el => getComputedStyle(el).width), '19px')
      await update.screenshot({ path: path.join(output, 'update-idle.png') })
      await update.hover()
      assert.equal(await background(), 'rgba(0, 0, 0, 0)')
      await w.emulateMedia({ reducedMotion: 'reduce', colorScheme: 'light' })
      assert.equal(
        await update.locator('svg').evaluate((el) => getComputedStyle(el).animationName),
        'none'
      )
      await w.emulateMedia({ reducedMotion: 'no-preference', colorScheme: 'dark' })
      await app.evaluate(({ BrowserWindow }) =>
        BrowserWindow.getAllWindows()[0].webContents.send('state', 'release', {
          version: '1.2.3',
          percent: 42,
        })
      )
      await w.getByTitle('Обновление · 42%').waitFor()
      assert.equal(await background(), 'rgba(0, 0, 0, 0)')
      await app.evaluate(({ BrowserWindow }) =>
        BrowserWindow.getAllWindows()[0].webContents.send('state', 'release', {})
      )
      const firstProfile = w.locator('.profile').first()
      const secondProfile = w.locator('.profile').nth(1)
      const before = (await secondProfile.boundingBox()).y
      await firstProfile.click({ button: 'right' })
      await w.getByText('Создать папку', { exact: true }).click()
      await w.locator('.folderChoices [title="Работа"]').click()
      await w.locator('.folderRows button').first().click()
      await w.getByLabel('Без фона').check()
      await w.locator('.folderPaint').screenshot({ path: path.join(output, 'paint38.png') })
      await shot('folder-editor')
      await w.getByText('Сохранить · 1', { exact: true }).click()
      await firstProfile.click({ button: 'right' })
      await w.getByText('Создать папку', { exact: true }).click()
      await w.locator('.folderChoices [title="Боты"]').click()
      await w.locator('.folderRows button').last().click()
      await w.getByText('Сохранить · 1', { exact: true }).click()
      await w.locator('.folderIcon').nth(1).waitFor()
      assert.equal(
        await w
          .locator('.folderIcon')
          .first()
          .evaluate((e) => getComputedStyle(e).backgroundColor),
        'rgba(0, 0, 0, 0)'
      )
      assert.equal(await w.locator('.folderIcon[data-plain]').count(), 1)
      await w.locator('.folderIcon').first().click()
      await w.waitForFunction(() => document.querySelectorAll('.chatRow').length === 1)
      await w.locator('.sideHead').hover()
      await w.locator('.folderIcon').first().hover()
      await w.getByRole('tooltip').filter({ hasText: 'Чатов' }).waitFor()
      assert.equal(
        await w.locator('.folderContour .outlineBase').evaluate((e) => getComputedStyle(e).stroke),
        'rgb(193, 250, 69)'
      )
      assert.equal(
        await w
          .locator('.folderIcon[aria-pressed=true]')
          .evaluate((e) => getComputedStyle(e).outlineColor),
        'rgb(193, 250, 69)'
      )
      assert.equal(
        await w.locator('.outlineBase').evaluate((e) => getComputedStyle(e).strokeWidth),
        '2px'
      )
      assert.ok(await w.locator('.outlineBase').evaluate(path=>{
        const bar=path.getBoundingClientRect()
        const rail=path.closest('.rail').getBoundingClientRect()
        return bar.width===0 && Math.abs(bar.x-rail.right)<1
      }))
      await w.locator('.sideHead').hover()
      const barMotion = () => w.locator('.folderContour').evaluate(el => getComputedStyle(el).animationName)
      assert.equal(await w.locator('.folderContour .orbit').count(), 0)
      await w.waitForTimeout(330)
      const mockCounts = async (count) => {
        const profiles = await w.evaluate(
          async () => (await window.glom.invoke('get')).result.profiles
        )
        if (count) for (const chat of profiles[0].chats) chat.unread = count
        await app.evaluate(
          ({ BrowserWindow }, rows) =>
            BrowserWindow.getAllWindows()[0].webContents.send('state', 'profiles', rows),
          profiles
        )
        await w.waitForFunction(
          (n) => document.querySelectorAll('.profileStack.expanded .railCount').length === n,
          count ? 3 : 0
        )
        await w.waitForTimeout(100)
      }
      const basePath = await w.locator('.outlineBase').getAttribute('d')
      for (const count of [1, 12, 100]) {
        await mockCounts(count)
        const gap = await w.locator('.outlineBase').evaluate((path) => {
          const origin = path.ownerSVGElement.getBoundingClientRect()
          const badges = Array.from(path.closest('.profileStack').querySelectorAll('.railCount'), (el) =>
            el.getBoundingClientRect()
          )
          let min = Infinity
          for (let i = 0; i < path.getTotalLength(); i += 0.5) {
            const p = path.getPointAtLength(i)
            for (const b of badges) {
              const r = b.height / 2
              const dx = Math.max(b.left + r - origin.left - p.x, origin.left + p.x - b.right + r, 0)
              min = Math.min(min, Math.hypot(dx, b.top + r - origin.top - p.y) - r)
            }
          }
          return min
        })
        await w.locator('.profiles').screenshot({ path: path.join(output, 'rail38-' + count + '.png') })
        assert.ok(gap >= 2, 'badge clearance ' + gap)
      }
      await mockCounts(0)
      assert.equal(await w.locator('.outlineBase').getAttribute('d'), basePath)
      await shot('folder-stack')
      if (!(await w.evaluate(() => matchMedia('(prefers-reduced-motion: reduce)').matches)))
        assert.equal(await barMotion(), 'selectionBreath')
      for (const value of [false, true]) {
        await w.evaluate(value => window.glom.invoke('setting', {key: 'outlineGlow', value}), value)
        await w.locator(value ? '[data-glow=on]' : '[data-glow=off]').waitFor()
        if (!value) assert.equal(await barMotion(), 'none')
      }
      assert.ok((await secondProfile.boundingBox()).y > before + 20)
      await w.keyboard.press('Control+2')
      await w.locator('.sideHead h2').filter({ hasText: 'Личный' }).waitFor()
      assert.equal(await w.locator('.chatRow').count(), 3)
      assert.equal(await w.locator('.chatRow .badge').count(), 0)
      await w.locator('.sidebar').screenshot({ path: path.join(output, 'list-account.png') })
      await w.keyboard.press('Control+0')
      await w.locator('.chatRow').nth(8).waitFor()
      assert.equal(await w.locator('.chatRow .badge').count(), 9)
      const divider = w.locator('.listDivider')
      const sidebar = w.locator('.sidebar')
      async function checkWidth(mode, capture = true) {
        await w.locator('.workspace[data-width="' + mode + '"]').waitFor()
        await sidebar.evaluate(async (el) => {
          el.getBoundingClientRect()
          await Promise.all(el.parentElement.getAnimations().map((a) => a.finished))
        })
        if (capture) await sidebar.screenshot({ path: path.join(output, 'list-' + mode + '.png') })
        return (await sidebar.boundingBox()).width
      }
      const narrow = await checkWidth('min')
      await divider.click()
      assert.ok((await checkWidth('max')) > narrow)
      const bar = await divider.boundingBox()
      await w.mouse.move(bar.x + 5, bar.y + 45)
      await w.mouse.down()
      await w.mouse.move(bar.x - 300, bar.y + 45, { steps: 10 })
      await w.mouse.up()
      assert.equal(await checkWidth('icons'), 80)
      assert.ok(await w.locator('.chatRow .unread').first().isVisible())
      assert.ok(await w.locator('.chatRow strong').first().isHidden())
      await w.keyboard.press('Control+k')
      await w.locator('.search input:focus').waitFor()
      await checkWidth('min')
      console.log('PASS chat list widths, badges, drag and search')
      console.log('PASS account and unified inbox shortcuts')
      assert.match(await w.locator('.chatRow').first().innerText(), /Вера Мельникова/)
      assert.equal(await w.locator('.chatRow').filter({ hasText: 'Олег Миронов' }).locator('.unread').innerText(), '3')
      assert.equal(await w.locator('.origin').count(), 0)
      await w.locator('.profile').first().hover()
      await w.getByRole('tooltip').filter({ hasText: 'В сети' }).waitFor()
      const chat = w.locator('.chatRow').filter({ hasText: 'Вера Мельникова' })
      await chat.click({ button: 'right' })
      await w.getByText('Добавить в папку', { exact: true }).click()
      const assignment = w.locator('.chatFolders button').first()
      const wasSelected = await assignment.getAttribute('aria-pressed')
      await assignment.click()
      await w.locator('dialog .primary').click()
      await w.locator('.chatFolders').waitFor({ state: 'detached' })
      await chat.click({ button: 'right' })
      await w.getByText('Добавить в папку', { exact: true }).click()
      await assignment.waitFor()
      assert.notEqual(await assignment.getAttribute('aria-pressed'), wasSelected)
      await assignment.click()
      await w.locator('dialog .primary').click()
      await chat.click()
      await w.locator('.line').first().waitFor()
      assert.equal(await w.locator('.profile .dot, .chatHead small').count(), 0)
      assert.equal(await w.locator('.sideHead h2 .dot').count(), 0) // Unified inbox
      await w.locator('.trans.done').first().waitFor({ timeout: 20000 })
      await shot('chat')
      await w.locator('.chatIdentity').click()
      await w.getByTitle('Открыть фото контакта').click()
      await w.locator('.viewer').waitFor()
      await w.getByTitle('Увеличить', { exact: true }).click()
      await w.getByText('150%', { exact: true }).waitFor()
      await w.locator('.viewerStage').click({ position: { x: 12, y: 12 } })
      await w.locator('.viewer').waitFor({ state: 'detached' })
      await w.getByTitle('Закрыть карточку').click()
      await w.getByTitle('Открыть фотографию', { exact: true }).first().click()
      const bounds = () =>
        app.evaluate(({ BrowserWindow }) => {
          const win = BrowserWindow.getAllWindows().find((w) => !w.getParentWindow())
          return [win.getBounds(), win.isFullScreen(), win.isMaximized()]
        })
      const beforeFull = await bounds()
      async function expand() {
        const [child] = await Promise.all([
          app.waitForEvent('window', { timeout: 15000 }),
          w.getByTitle('На весь экран', { exact: true }).click({ timeout: 10000 }),
        ])
        await child.locator('.fullscreenMedia').waitFor({ timeout: 6000 })
        assert.deepEqual(await bounds(), beforeFull)
        return child
      }
      const photoWindow = await expand()
      await photoWindow.locator('img').waitFor()
      await photoWindow.getByTitle('Выйти из полноэкранного режима').click()
      await w.locator('.viewer button[title="На весь экран"]:enabled').waitFor()
      assert.deepEqual(await bounds(), beforeFull)
      await w.getByTitle('Закрыть просмотр').click()
      if (process.env.PV_TEST_VIDEO) {
        await w.locator('.videoPreview').first().scrollIntoViewIfNeeded()
        await w.waitForFunction(() => document.querySelector('.videoPreview video')?.readyState >= 2)
        await w
          .locator('.videoPreview')
          .first()
          .evaluate((e) => {
            if (
              Math.abs(
                e.getBoundingClientRect().width - e.querySelector('video').getBoundingClientRect().width
              ) > 1
            )
              throw Error('preview gap')
          })
        await w
          .locator('.videoPreview')
          .first()
          .locator('xpath=ancestor::div[contains(@class,"bubble")][1]')
          .screenshot({ path: path.join(output, 'video36.png') })
        await w.locator('.videoPreview').first().click()
        await w.waitForFunction(() => document.querySelector('.viewer video')?.currentTime > 0.15)
        await w.locator('.viewer video').evaluate((v) => {
          v.pause()
          v.currentTime = v.duration / 2
        })
        const videoWindow = await expand()
        await videoWindow.waitForFunction(() => {
          const v = document.querySelector('.viewer video')
          return v?.paused && v.currentTime >= v.duration / 2 - 0.05
        })
        await videoWindow.locator('video').evaluate((v) => v.play())
        await videoWindow.waitForFunction(() => {
          const v = document.querySelector('video')
          return v.currentTime > v.duration / 2 + 0.1
        })
        await videoWindow.keyboard.press('Escape').catch((e) => {
          if (!videoWindow.isClosed()) throw e
        })
        await w.locator('.viewer button[title="На весь экран"]:enabled').waitFor()
        assert.deepEqual(await bounds(), beforeFull)
        await w.keyboard.press('Escape')
        await w.locator('.viewer').waitFor({ state: 'detached' })
      }
      console.log('PASS folder membership and animation, counts, avatar, zoom and fullscreen')
      await w.locator('.forwardLabel').first().click({ button: 'right' })
      await w.getByText('Переслать', { exact: true }).click()
      const search = w.getByPlaceholder('Поиск по чатам')
      await search.fill('команда')
      await w.locator('.forwardList button').click()
      await search.fill('Катя')
      await w.locator('.forwardList button').click()
      await w.getByText('Переслать · 2').click()
      await w.locator('.forwardList').waitFor({ state: 'detached' })
      assert.deepEqual(await app.evaluate(() => global.forwards.map((key) => JSON.parse(key)[2])), [
        '3',
        '6',
      ])
      await app.evaluate(() => {
        global.rejectForward = global.forwards[1]
      })
      await w.locator('.forwardLabel').first().click({ button: 'right' })
      await w.getByText('Переслать', { exact: true }).click()
      await search.fill('Катя')
      await w.locator('.forwardList button').click()
      await w.getByText('Переслать · 1').click()
      await w.getByText('Отправить копию · 1').click()
      await w.locator('.forwardList').waitFor({ state: 'detached' })
      assert.equal(
        await app.evaluate(
          () => global.calls.filter((x) => x[1] === 'send' && x[2] === global.rejectForward).length
        ),
        1
      )
      console.log('PASS chronological order and unread badge, profile tooltip, search and multi-forward')
      await w.locator('.trans').first().click()
      assert.match(
        await w.locator('.speech').first().innerText(),
        process.env.PV_VOICE_NATIVE && process.env.PV_VOICE_TEST_JFK ? /country/i : /Пример/
      )
      console.log('PASS automatic transcript collapsed and expanded')
      await w.locator('.trans').first().click()
      const top = () =>
        w.locator('.messages').evaluate((s) => {
          const y = s.getBoundingClientRect().top
          const el = [...s.querySelectorAll('[data-id]')].find(
            (x) => x.getBoundingClientRect().bottom >= y
          )
          return [el.dataset.id, el.getBoundingClientRect().top - y]
        })
      await w.locator('.messages').evaluate((s) => {
        s.scrollTop = 65
      })
      const old = await top()
      await w.waitForFunction(() => document.querySelector('.messages .windowRows')?.dataset.total === '96')
      await w.waitForTimeout(100)
      const updated = await top()
      assert.equal(old[0], updated[0])
      assert.ok(Math.abs(old[1] - updated[1]) < 2)
      assert.equal(
        await w
          .locator('[data-id]')
          .evaluateAll((nodes) => new Set(nodes.map((el) => el.dataset.id)).size === nodes.length && nodes.length < 96),
        true
      )
      console.log('PASS prepend anchor delta', Math.abs(old[1] - updated[1]))
      await w.getByTitle('Вниз', { exact: true }).click()
      await w.locator('textarea').fill('Тестовый черновик')
      await w.locator('.chatRow').filter({ hasText: 'Планирование' }).click()
      assert.equal(await w.locator('textarea').inputValue(), '')
      await chat.click()
      await w.waitForFunction(() => document.querySelector('textarea').value === 'Тестовый черновик')
      await w.locator('textarea').press('Enter')
      await w.locator('.line').getByText('Тестовый черновик', { exact: true }).waitFor()
      if (process.env.PV_VOICE_TEST_JFK) {
        await w.getByTitle('Записать голосовое', { exact: true }).click()
        await w.locator('.recording').waitFor()
        await w.waitForTimeout(1400)
        await w.getByTitle('Остановить и прослушать').click()
        await w.locator('.composer audio').waitFor()
        const sig = await w.locator('.composer audio').evaluate(async (el) => {
          const b = await (await fetch(el.src)).arrayBuffer()
          return [String.fromCharCode(...new Uint8Array(b).slice(0, 4)), b.byteLength]
        })
        assert.equal(sig[0], 'OggS')
        assert.ok(sig[1] > 100)
        await w.getByTitle('Убрать файл').click()
        console.log('PASS Ogg Opus from prerecorded speech fixture')
      }
      await chat.click({ button: 'right' })
      await w.getByText('Без уведомлений', { exact: true }).click()
      await w.locator('.chatHead .lucide-bell-off').waitFor()
      await w.getByTitle('Настройки', { exact: true }).click()
      await shot('settings')
      await w.getByText('Агенты MCP', { exact: true }).click()
      await shot('agents')
      await w.getByText('Внешний вид', { exact: true }).click()
      await w.getByRole('button', { name: 'Основной цвет · Лайм', pressed: true }).waitFor()
      await shot('outline')
      await w.getByRole('button', { name: 'Основной цвет · Мята' }).click()
      await w.getByRole('button', { name: 'Основной цвет · Мята', pressed: true }).waitFor()
      await w.getByRole('switch', { name: /Неоновое свечение/ }).click()
      await w.locator('.app[data-glow="off"]').waitFor()
      assert.equal(await w.locator('.folderContour').count(), 0)
      await w.getByRole('button', { name: 'Входящие · Синий' }).click()
      await w.getByRole('button', { name: 'Исходящие · Сиреневый' }).click()
      await w.locator('.app[data-incoming="blue"][data-outgoing="purple"]').waitFor()
      await w.locator('.preferences select').first().selectOption('light')
      await w.getByTitle('Закрыть диалог').click()
      await app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0].setSize(900, 620))
      await shot('small')
      assert.equal(await w.locator('.workspace').evaluate((e) => e.scrollWidth - e.clientWidth), 0)
      await w.getByTitle('Настройки', { exact: true }).click()
      await w.getByText('Система', { exact: true }).click()
      await w.getByText('Glom Core ' + core.version, { exact: false }).waitFor()
      const frequency = w.locator('select:has(option[value="1440"])')
      assert.equal(await frequency.inputValue(), '5')
      for (const value of [30, 60, 240, 5, 1440]) {
        await frequency.selectOption(String(value))
        await w.waitForFunction(
          async (v) => (await window.glom.invoke('get')).result.settings.updateMinutes === v,
          value
        )
      }
      await w.getByText('Чаты и голосовые', { exact: true }).click()
      // Preferences are controlled by an asynchronous main-process update.
      const autoRead = w.getByRole('switch').first()
      assert.equal(await autoRead.isChecked(), true)
      await autoRead.click()
      await w.locator('[role="switch"]').first().and(w.locator(':not(:checked)')).waitFor()
      await w.getByTitle('Закрыть диалог').click()
      await w.locator('.chatRow').filter({ hasText: 'Олег Миронов' }).click()
      await w.waitForTimeout(750)
      assert.equal(await app.evaluate(() => global.calls.filter((x) => x[1] === 'markRead').length), 0)
      await divider.press('Home')
      await checkWidth('icons', false)
      await w.locator('.chatRow.selected').waitFor()
      await w.locator('.chatHead .badge').waitFor()
      await divider.press('End')
      await checkWidth('max', false)
      assert.equal(await w.locator('.workspace').evaluate((e) => e.scrollWidth - e.clientWidth), 0)
      console.log('PASS message, draft, mute, appearance, no unwanted receipts')
    },
    b
  )
  await launch(
    'chats',
    async (w, shot, app) => {
      await w.locator('.chatRow').nth(8).waitFor()
      await w.locator('.workspace[data-width="max"]').waitFor()
      assert.equal(await w.locator('html').getAttribute('data-theme'), 'light')
      await app.evaluate(({ BrowserWindow }) =>
        BrowserWindow.getAllWindows()[0].webContents.send('state', 'release', { version: '1.2.3' })
      )
      await w.locator('.updateRail').screenshot({ path: path.join(output, 'update-light.png') })
      assert.equal(
        await w.locator('.updateRail svg').evaluate((el) => getComputedStyle(el).animationName),
        (await w.evaluate(() => matchMedia('(prefers-reduced-motion: reduce)').matches)) ? 'none' : 'updatePulse'
      )
      await app.evaluate(({ BrowserWindow }) =>
        BrowserWindow.getAllWindows()[0].webContents.send('state', 'release', {})
      )
      assert.equal(await w.locator('.folderIcon').count(), 2)
      assert.equal(await w.locator('.folderIcon[data-plain]').count(), 1)
      assert.equal(await w.locator('.app').getAttribute('data-glow'), 'off')
      assert.equal(
        await w.locator('.app').evaluate((e) => e.style.getPropertyValue('--outline-color')),
        '#52e4b7'
      )
      assert.equal(await w.locator('.app[data-incoming="blue"][data-outgoing="purple"]').count(), 1)
      assert.equal(
        await w
          .locator('.chatRow')
          .filter({ hasText: 'Вера Мельникова' })
          .locator('.lucide-bell-off')
          .count(),
        1
      )
      await w.getByTitle('Настройки', { exact: true }).click()
      await w.getByText('Система', { exact: true }).click()
      await w.getByText('Glom Core ' + core.version, { exact: false }).waitFor()
      const frequency = w.locator('select:has(option[value="1440"])')
      assert.equal(await frequency.inputValue(), '1440')
      for (const value of [5]) {
        await frequency.selectOption(String(value))
        await w.waitForFunction(
          async (v) => (await window.glom.invoke('get')).result.settings.updateMinutes === v,
          value
        )
      }
      await w.getByText('Чаты и голосовые', { exact: true }).click()
      const autoRead = w.getByRole('switch').first()
      assert.equal(await autoRead.isChecked(), false)
      await autoRead.click()
      await w.locator('[role="switch"]').first().and(w.locator(':checked')).waitFor()
      await w.getByTitle('Закрыть диалог').click()
      await w.locator('.chatRow').filter({ hasText: 'Олег Миронов' }).click()
      await app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0].focus())
      const receipts = () => app.evaluate(() => global.calls.filter((x) => x[1] === 'markRead').length)
      for (let i = 0; i < 40 && !(await receipts()); i++) await w.waitForTimeout(100)
      await w.waitForTimeout(900)
      assert.equal(await receipts(), 1)
      await w.locator('.chatRow').filter({ hasText: 'Олег Миронов' }).click({ button: 'right' })
      await w.getByText('Удалить из списка', { exact: true }).click()
      await w.locator('dialog').getByText('Удалить из списка', { exact: true }).click()
      await w.waitForFunction(() => document.querySelectorAll('.chatRow').length === 8)
      console.log('PASS settings restored, single visible receipt and local removal')
      await w.evaluate(async () => {
        await window.glom.invoke('setting', { key: 'autoRead', value: false })
        await window.glom.invoke('setting', { key: 'notify', value: true })
      })
      await app.evaluate(({ BrowserWindow }) => {
        BrowserWindow.getAllWindows()[0].close()
        global.incomingTest = true
      })
      for (let i = 0; i < 60 && !(await app.evaluate(() => !!global.mockNotice)); i++)
        await w.waitForTimeout(100)
      assert.ok(
        await app.evaluate(({ BrowserWindow }) => {
          const win = BrowserWindow.getAllWindows()[0]
          if (win.isVisible() || !global.mockNotice) return false
          global.mockNotice.emit('click')
          return win.isVisible()
        })
      )
      await w.locator('.chatHead').filter({ hasText: 'Планирование' }).waitFor()
      await w.locator('.messages').getByText('Тест уведомления').waitFor()
      assert.equal(await receipts(), 1)
      console.log('PASS mocked notification reopens correct profile from tray')
    },
    b
  )
  assert.deepEqual(failures, [])
} finally {
  await Promise.all([a, b].map((dir) => rm(dir, { recursive: true, force: true })))
}

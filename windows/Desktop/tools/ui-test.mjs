import { _electron } from 'playwright-core'
import { mkdtemp, rm, mkdir } from 'node:fs/promises'
import path from 'node:path'
import os from 'node:os'
import assert from 'node:assert/strict'
import { fileURLToPath } from 'node:url'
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
      await shot('failed')
      throw e
    }
  } finally {
    await electron.close()
  }
}
const tmp = () => mkdtemp(path.join(os.tmpdir(), 'pingvela-test-'))
const a = await tmp(),
  b = await tmp()
try {
  await launch(
    'login',
    async (w, shot, app) => {
      await w.locator('.login').waitFor()
      await w.emulateMedia({ colorScheme: 'dark' })
      await shot('login')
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
      await w.locator('input[type=tel]').fill('+12025550100')
      await w.getByText('Продолжить').click()
      await w.getByPlaceholder('Код подтверждения').fill('1234')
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
      await w.keyboard.press('Control+2')
      await w.locator('.sideHead h2').filter({ hasText: 'Личный' }).waitFor()
      assert.equal(await w.locator('.chatRow').count(), 3)
      await w.keyboard.press('Control+0')
      await w.locator('.chatRow').nth(8).waitFor()
      console.log('PASS account and unified inbox shortcuts')
      const chat = w.locator('.chatRow').first()
      await chat.click()
      await w.locator('.line').first().waitFor()
      await w.locator('.trans.done').first().waitFor({ timeout: 20000 })
      await shot('chat')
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
      await w.waitForFunction(() => document.querySelectorAll('.line').length === 96)
      await w.waitForTimeout(100)
      const updated = await top()
      assert.equal(old[0], updated[0])
      assert.ok(Math.abs(old[1] - updated[1]) < 2)
      assert.equal(
        await w
          .locator('[data-id]')
          .evaluateAll((nodes) => new Set(nodes.map((el) => el.dataset.id)).size),
        96
      )
      console.log('PASS prepend anchor delta', Math.abs(old[1] - updated[1]))
      await w.getByTitle('Вниз', { exact: true }).click()
      await w.locator('textarea').fill('Тестовый черновик')
      await w.locator('.chatRow').nth(1).click()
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
      await w.locator('.preferences select').first().selectOption('light')
      await w.getByTitle('Закрыть диалог').click()
      await app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0].setSize(900, 620))
      await shot('small')
      assert.equal(await w.locator('.workspace').evaluate((e) => e.scrollWidth - e.clientWidth), 0)
      await w.getByTitle('Настройки', { exact: true }).click()
      await w.getByText('Чаты и голосовые', { exact: true }).click()
      await w.getByRole('switch').first().uncheck()
      await w.getByTitle('Закрыть диалог').click()
      await w.locator('.chatRow').nth(2).click()
      await w.waitForTimeout(750)
      assert.equal(await app.evaluate(() => global.calls.filter((x) => x[1] === 'markRead').length), 0)
      console.log('PASS message, draft, mute, appearance, no unwanted receipts')
    },
    b
  )
  await launch(
    'chats',
    async (w, shot, app) => {
      await w.locator('.chatRow').nth(8).waitFor()
      assert.equal(await w.locator('html').getAttribute('data-theme'), 'light')
      assert.equal(await w.locator('.chatRow').first().locator('.lucide-bell-off').count(), 1)
      await w.getByTitle('Настройки', { exact: true }).click()
      await w.getByText('Чаты и голосовые', { exact: true }).click()
      await w.getByRole('switch').first().check()
      await w.getByTitle('Закрыть диалог').click()
      await w.locator('.chatRow').nth(2).click()
      await w.waitForTimeout(900)
      assert.equal(await app.evaluate(() => global.calls.filter((x) => x[1] === 'markRead').length), 1)
      await w.locator('.chatRow').nth(2).click({ button: 'right' })
      await w.getByText('Удалить из списка', { exact: true }).click()
      await w.locator('dialog').getByText('Удалить из списка', { exact: true }).click()
      await w.waitForFunction(() => document.querySelectorAll('.chatRow').length === 8)
      console.log('PASS settings restored, single visible receipt and local removal')
    },
    b
  )
  assert.deepEqual(failures, [])
} finally {
  await Promise.all([a, b].map((dir) => rm(dir, { recursive: true, force: true })))
}

import { _electron } from 'playwright-core'
import { mkdtemp, rm } from 'node:fs/promises'
import path from 'node:path'
import os from 'node:os'
import assert from 'node:assert/strict'
const dir = await mkdtemp(path.join(os.tmpdir(), 'glom-test-'))
const launch = () =>
  _electron.launch({
    args: [path.resolve('tests/fixture.cjs')],
    env: { ...process.env, PV_FIXTURE: 'chats', PV_UI_TEMP: dir },
  })
let app = await launch()
try {
  const open = async () => {
    const w = await app.firstWindow()
    w.setDefaultTimeout(5000)
    w.on('pageerror', (e) => console.error(e.message))
    await w.locator('.chatRow').first().click()
    await w.locator('.line').first().waitFor()
    await w.locator('.rail [title="Настройки"]').click()
    await w.getByText('Внешний вид', { exact: true }).click()
    return w
  }
  let w = await open()
  const menu = () => w.getByLabel('Фон переписки', { exact: false }).first()
  const range = () => w.locator('.wallIntensity input')
  const select = async (mode) => {
    await menu().selectOption(mode)
    await w.waitForFunction(
      (mode) => (document.querySelector('.wallSample') !== null) === (mode !== 'off'),
      mode
    )
  }
  assert.equal(await menu().inputValue(), 'orbit')
  assert.equal(await range().inputValue(), '45')
  assert.ok((await w.locator('.wallSample').boundingBox()).height >= 90)
  await w.locator('.preferences section').screenshot({ path: 'out/wall-settings.png' })
  const mask = () =>
    w.locator('.wallSample .wallpaper > div').evaluate((el) => getComputedStyle(el).maskImage)
  const orbit = await mask()
  assert.ok(orbit.includes('data:image/png'))
  await select('quiet')
  await w.waitForTimeout(150)
  assert.notEqual(await mask(), orbit)
  await select('sparks')
  await w.locator('.wallSample i').first().waitFor()
  assert.equal(
    await w
      .locator('.wallSample i')
      .first()
      .evaluate((el) => el.getAnimations().length),
    1
  )
  await range().fill('67')
  await w.waitForFunction(
    () => document.querySelector('.chatSurface .wallpaper > div').style.opacity === '0.67'
  )
  await app.close()
  app = await launch()
  w = await open()
  assert.equal(await menu().inputValue(), 'sparks')
  assert.equal(await range().inputValue(), '67')
  const power = async () => {
    await w.getByText('Система', { exact: true }).click()
    await w.getByRole('switch', { name: /Для слабых ПК/ }).click()
    await w.getByText('Внешний вид', { exact: true }).click()
  }
  await power()
  await w.locator('[data-power=low]').waitFor()
  assert.equal(await w.locator('.chatSurface .wallpaper').count(), 1)
  assert.equal(await w.locator('.wallpaper i, .wallpaper span').count(), 0)
  await w.keyboard.press('Escape')
  await w.reload()
  await w.locator('[data-power=low]').waitFor()
  await w.locator('.chatRow').first().click()
  await w.locator('.photo .placeholder').first().waitFor()
  await w.getByTitle('Распознать речь', { exact: true }).first().click()
  await w.getByText('Пример расшифровки голосового сообщения.').first().waitFor()
  await w.locator('.photo .placeholder').first().click()
  await w.locator('.photo img').first().waitFor()
  await w.keyboard.press('Escape')
  await w.locator('.rail [title="Настройки"]').click()
  await power()
  await w.locator('.chatSurface .wallpaper').waitFor()
  assert.equal(await menu().inputValue(), 'sparks')
  assert.equal(await range().inputValue(), '67')
  await select('off')
  assert.equal(await w.locator('.wallpaper').count(), 0)
  await select('orbit')
  assert.equal(await range().inputValue(), '67')
  console.log('PASS wallpapers, persisted intensity and mode, low power, off and restore')
} finally {
  await app.close()
  await rm(dir, { recursive: true, force: true, maxRetries: 4 })
}

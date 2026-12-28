import { _electron } from 'playwright-core'
import { mkdtemp, mkdir, rm } from 'node:fs/promises'
import path from 'node:path'
import os from 'node:os'
import assert from 'node:assert/strict'

const output = path.resolve('out/glom')
await mkdir(output, { recursive: true })
for (const scale of [1, 1.5]) {
  const dir = await mkdtemp(path.join(os.tmpdir(), 'glom-test-'))
  const app = await _electron.launch({
    args: ['--force-device-scale-factor=' + scale, path.resolve('tests/fixture.cjs')],
    env: { ...process.env, PV_FIXTURE: 'chats', GLOM_INITIALS: '1', PV_UI_TEMP: dir },
  })
  try {
    const w = await app.firstWindow()
    w.setDefaultTimeout(5000)
    await w.locator('.chatRow').nth(8).waitFor()
    const pulse = () =>
      app.evaluate(({ BrowserWindow }) =>
        BrowserWindow.getAllWindows()[0].webContents.send('state', 'messagePulse', { slot: 'fixture' })
      )
    const active = w.locator('.glom-orbit.pulse')
    const setTheme = async (theme) => {
      await w.evaluate((value) => window.glom.invoke('setting', { key: 'theme', value }), theme)
      await w.locator('html[data-theme="' + theme + '"]').waitFor()
      await w.waitForTimeout(350)
    }
    const shot = (name) => w.screenshot({ path: path.join(output, name + '.png'), scale: 'css' })
    await w.clock.install()
    await w.emulateMedia({ reducedMotion: 'no-preference' })
    for (const width of [890, 1225]) {
      await app.evaluate(
        ({ BrowserWindow }, x) =>
          BrowserWindow.getAllWindows()[0].setContentSize(x, x === 890 ? 610 : 825),
        width
      )
      for (const theme of ['dark', 'light']) {
        await setTheme(theme)
        assert.equal(await w.locator('.glom-orbit i').count(), 6)
        assert.ok(await w.locator('.glom-orbit img').evaluate((i) => i.naturalWidth > 0))
        assert.ok(await w.locator('.workspace').evaluate((e) => e.scrollWidth <= e.clientWidth))
        await shot(theme + '-' + width + '-' + scale)
      }
    }
    await setTheme('dark')
    await pulse()
    await active.waitFor()
    const start = () =>
      w
        .locator('.glom-orbit i')
        .first()
        .evaluate((e) => e.getAnimations()[0].startTime)
    await w.waitForTimeout(100)
    const t = await start()
    for (let i = 0; i < 4; i++) await pulse()
    assert.equal(await start(), t)
    await active.waitFor({ state: 'detached' })
    await w.emulateMedia({ reducedMotion: 'reduce' })
    await pulse()
    await w.waitForTimeout(150)
    assert.equal(await active.count(), 0)
    await w.emulateMedia({ reducedMotion: 'no-preference' })
    await pulse()
    await active.waitFor()
    if (scale === 1) {
      // Sample the actual CSS animations at fixed times, independent of capture speed.
      await w.evaluate(() =>
        document
          .getAnimations()
          .filter((a) => a.animationName === 'glom-wave')
          .forEach((a) => a.pause())
      )

      await w.clock.pauseAt(new Date(Date.now() + 100))
      for (let i = 0; i <= 60; i++) {
        await w.evaluate(
          (ms) =>
            document
              .getAnimations()
              .filter((a) => a.animationName === 'glom-wave')
              .forEach((a) => (a.currentTime = ms)),
          (i * 1000) / 24
        )
        await shot('frame' + String(i).padStart(3, '0'))
      }
      await w.clock.resume()
      await w.waitForTimeout(2600)
      await pulse()
    }
    await w.locator('.chatList .chatRow').first().click()
    await w.locator('.conversation').waitFor()
    assert.equal(await active.count(), 0)
    for (const theme of ['dark', 'light']) {
      await setTheme(theme)
      await shot(theme + '-chat-' + scale)
    }
    console.log('PASS Glom themes and motion', scale)
  } finally {
    await app.close()
    await rm(dir, { recursive: true, force: true })
  }
}

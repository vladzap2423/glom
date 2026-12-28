import { _electron } from 'playwright-core'
import { mkdtemp, mkdir, rm, readFile } from 'node:fs/promises'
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
        const looping = await w.locator('.glom-orbit').evaluate((node) =>
          node.getAnimations({ subtree: true }).filter((a) => a.effect.getTiming().iterations === Infinity).length
        )
        assert.equal(looping, 8)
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
    await setTheme('light')
    await pulse()
    await active.waitFor()
    await app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0].hide())

    await active.waitFor({ state: 'detached', timeout: 1000 })
    await pulse()
    await app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0].showInactive())

    await w.waitForTimeout(100)
    assert.equal(await active.count(), 0)
    await setTheme('dark')
    await pulse()
    await active.waitFor()
    await w.emulateMedia({ reducedMotion: 'reduce' })
    await active.waitFor({ state: 'detached' })
    assert.equal(await w.locator('.glom-orbit').evaluate((n) => n.getAnimations({ subtree: true }).length), 0)
    await pulse()
    await w.waitForTimeout(150)
    assert.equal(await active.count(), 0)
    await w.emulateMedia({ reducedMotion: 'no-preference' })
    await w.waitForTimeout(150)
    await pulse()
    await active.waitFor()
    if (scale === 1) {
      // Sample the actual CSS animations at fixed times, independent of capture speed.
      const samples = await active.evaluateHandle((node) => {
        const animations = node.getAnimations({ subtree: true })
        if (animations.length !== 8) throw Error('Expected six CSS waves, a halo and a logo pulse')
        return animations.map((a) => {
          const effect = a.effect
          const anim = effect.target.animate(effect.getKeyframes(), {
            ...effect.getTiming(),
            pseudoElement: effect.pseudoElement,
            fill: 'both',
          })
          anim.pause()
          a.cancel()
          return anim
        })
      })
      for (let i = 0; i <= 60; i++) {
        await samples.evaluate(
          (animations, ms) => {
            for (const animation of animations) animation.currentTime = ms
          },
          (i * 1000) / 24
        )
        await shot('frame' + String(i).padStart(3, '0'))
      }
      await samples.evaluate((animations) => animations.forEach((a) => a.cancel()))
      await samples.dispose()
      const frame = (name) => readFile(path.join(output, name + '.png'))
      assert.ok(!(await frame('frame000')).equals(await frame('frame024')))
      await active.waitFor({ state: 'detached' })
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

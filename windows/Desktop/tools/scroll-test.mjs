import { _electron } from 'playwright-core'
import { mkdtemp, rm } from 'node:fs/promises'
import path from 'node:path'
import os from 'node:os'
import assert from 'node:assert/strict'
for (const mode of process.argv.slice(2).length ? process.argv.slice(2) : ['normal', 'low']) {
  const dir = await mkdtemp(path.join(os.tmpdir(), 'glom-test-'))
  const app = await _electron.launch({
    args: [path.resolve('tests/fixture.cjs')],
    env: { ...process.env, PV_FIXTURE: 'chats', GLOM_SCROLL_TEST: mode, PV_UI_TEMP: dir },
  })
  try {
    const w = await app.firstWindow()
    w.setDefaultTimeout(5000)
    await w.locator('.chatRow').first().waitFor()
    if (mode === 'low') {
      await w.getByTitle('Настройки', { exact: true }).click()
      await w.getByText('Внешний вид', { exact: true }).click()
      await w.getByRole('switch', { name: /Для слабых ПК/ }).click()
      await w.locator('[data-power=low]').waitFor()
      await w.keyboard.press('Escape')
      assert.equal(
        await w.locator('.glom-orbit').evaluate((n) => n.getAnimations({ subtree: true }).length),
        0
      )
    }
    const cpu = () =>
      app.evaluate(({ app }) => app.getAppMetrics().reduce((s, p) => s + p.cpu.cumulativeCPUUsage, 0))
    for (const selector of ['.chatList', '.messages']) {
      if (selector === '.messages') {
        await w.locator('.chatRow').first().click()
        await w.locator('.line').first().waitFor()
        if (process.env.GLOM_TEST_SILENCE && mode !== 'base') {
          await w.locator('.audio button').first().click()
          await w.locator('.audio[data-keep=true] [title="Пауза"]').waitFor()
        }
        for (const count of [96, 108]) {
          await w.locator(selector).evaluate((s) => (s.scrollTop = 65))
          await w.waitForFunction(
            (count) =>
              +(
                document.querySelector('.messages .windowRows')?.dataset.total ||
                document.querySelectorAll('.line').length
              ) >= count,
            count
          )
          await w.waitForTimeout(300)
        }
      }
      await w.waitForTimeout(500)
      const start = await cpu()
      const r = await w.locator(selector).evaluate(async (s) => {
        const row = s.matches('.chatList') ? '.chatRow' : '[data-id]'
        const t0 = performance.now(),
          frames = []
        let last = t0,
          blank = 0,
          max = 0
        const bounds = s.getBoundingClientRect()
        const y = bounds.top + s.clientHeight / 2
        for (let i = 0; i <= 300; i++) {
          const t = await new Promise(requestAnimationFrame)
          frames.push(t - last)
          last = t
          const nodes = s.querySelectorAll(row)
          max = Math.max(max, nodes.length)
          if (
            !nodes.length ||
            nodes[0].getBoundingClientRect().top > y ||
            nodes[nodes.length - 1].getBoundingClientRect().bottom < y
          )
            blank++
          s.scrollTop =
            160 + Math.min(4200, s.scrollHeight - s.clientHeight - 180) * (1 - Math.abs(1 - (i % 150) / 75))
        }
        return { ms: Math.round(last - t0), slow: frames.filter((t) => t > 25).length, max, blank }
      })
      const cpuMs = Math.round(((await cpu()) - start) * 1000)
      console.log(
        mode,
        selector,
        JSON.stringify({ ...r, cpuMs, percent: ((cpuMs * 100) / os.cpus().length / r.ms).toFixed(2) })
      )
      assert.equal(r.blank, 0)
      if (mode !== 'base') assert.ok(r.max < 80)
      if (selector === '.chatList') {
        await w.locator(selector).evaluate((s) => (s.scrollTop = s.scrollHeight))
        await w.waitForTimeout(240)
        assert.equal(
          await w.locator('.chatRow').last().getAttribute('aria-posinset'),
          mode === 'base' ? null : '240'
        )
        await w.locator(selector).evaluate((s) => (s.scrollTop = 0))
        await w.waitForTimeout(200)
      }
    }
    if (process.env.GLOM_TEST_SILENCE && mode !== 'base') {
      assert.equal(await w.locator('.audio [title="Пауза"]').count(), 1)
      await w.getByTitle('Вниз', { exact: true }).click()
      await w.locator('.audio [title="Пауза"]').click()
    }
  } finally {
    await app.close()
    await rm(dir, { recursive: true, force: true, maxRetries: 4 })
  }
}

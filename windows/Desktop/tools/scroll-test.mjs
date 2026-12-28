import { _electron } from 'playwright-core'
import { mkdtemp, rm } from 'node:fs/promises'
import path from 'node:path'
import os from 'node:os'
import assert from 'node:assert/strict'

const dir = await mkdtemp(path.join(os.tmpdir(), 'glom-test-'))
const app = await _electron.launch({
  args: [path.resolve('tests/fixture.cjs')],
  env: { ...process.env, PV_FIXTURE: 'chats', GLOM_SCROLL_TEST: '1', PV_UI_TEMP: dir },
})
try {
  const w = await app.firstWindow()
  await w.locator('.chatRow').nth(100).waitFor({ timeout: 10000 })
  await w.waitForTimeout(600)
  const cdp = await w.context().newCDPSession(w)
  await cdp.send('Performance.enable')
  const work = async () => (await cdp.send('Performance.getMetrics')).metrics.find(m => m.name === 'TaskDuration').value
  const cpu = () => app.evaluate(({ app }) => app.getAppMetrics().reduce((s,p) => s + p.cpu.cumulativeCPUUsage, 0))
  const before = await cpu()
  const start = await work()
  const result = await w.evaluate(async () => {
    const list = document.querySelector('.chatList')
    const times = []
    let prev = performance.now()
    const range = Math.min(4200, list.scrollHeight - list.clientHeight)
    for (let n = 0; n <= 300; n++) {
      const t = await new Promise(requestAnimationFrame)
      times.push(t - prev)
      prev = t
      list.scrollTop = range * (1 - Math.abs(1 - (n % 150) / 75))
    }
    return { rows: list.children.length, range, slowFrames: times.filter(t => t > 25).length,
      ms: Math.round(times.reduce((a,b) => a+b)) }
  })
  assert.ok(result.range > 3000)
  const taskMs = Math.round(((await work()) - start) * 1000)
  const cpuMs = Math.round(((await cpu()) - before) * 1000)
  const loads = await app.evaluate(() => global.calls.filter(([,op]) => op === 'avatar').length)
  console.log({ ...result, taskMs, cpuMs, loads })
} finally {
  await app.close()
  await rm(dir, { recursive: true, force: true, maxRetries: 4 })
}

import { _electron } from 'playwright-core'
import { mkdtemp, rm } from 'node:fs/promises'
import path from 'node:path'
import os from 'node:os'
import { fileURLToPath } from 'node:url'
const root = fileURLToPath(new URL('../', import.meta.url))
const dir = await mkdtemp(path.join(os.tmpdir(), 'pingvela-test-'))
const start = performance.now()
let app
try {
  app = await _electron.launch({
    args: [path.join(root, 'tests/fixture.cjs')],
    cwd: root,
    env: {
      ...process.env,
      PV_FIXTURE: 'chats',
      PV_UI_TEMP: dir,
      PV_VOICE_NATIVE: '',
      PV_VOICE_TEST_JFK: '',
    },
    timeout: 15000,
  })
  const w = await app.firstWindow({ timeout: 8000 })
  w.setDefaultTimeout(4000)
  const rows = w.locator('.chatRow')
  await rows.nth(8).waitFor()
  console.log('startMs', Math.round(performance.now() - start))
  const samples = []
  async function sample(stage) {
    const m = await app.evaluate(({ app }) =>
      app.getAppMetrics().map((p) => [p.memory.workingSetSize, p.cpu.cumulativeCPUUsage, p.pid])
    )
    const value = {
      stage,
      ms: Math.round(performance.now() - start),
      rssMiB: Math.round(m.reduce((n, p) => n + p[0], 0) / 1024),
      cpuSeconds: +m.reduce((n, p) => n + p[1], 0).toFixed(3),
      processes: m.length,
    }
    console.log(JSON.stringify(value))
    samples.push(value)
  }
  async function open(i) {
    return w.evaluate(async (index) => {
      const row = document.querySelectorAll('.chatRow')[index]
      const prev = document.querySelector('.messages [data-id]')
      const t = performance.now()
      row.click()
      for (let frame = 0; frame < 160; frame++) {
        await new Promise((resolve) => requestAnimationFrame(resolve))
        const node = document.querySelector('.messages [data-id]')
        if (node && node !== prev) {
          await new Promise((resolve) => requestAnimationFrame(resolve))
          return performance.now() - t
        }
      }
      throw Error('Chat failed to render')
    }, i)
  }
  console.log('firstMs', Math.round(await open(0)))
  await w.waitForTimeout(1400)
  await sample('idle-start')
  await w.waitForTimeout(16000)
  await sample('idle-end')
  const times = []
  const count = process.argv.includes('--stress') ? 900 : 180
  for (let i = 1; i <= count; i++) {
    times.push(await open(i % 9))
    if (i % (count / 4) === 0) await sample('switch-' + i)
  }
  times.sort((a, b) => a - b)
  console.log(
    count,
    'opens ms p50 p95 max',
    ...[times[count / 2 - 1], times[Math.ceil(count * 0.95) - 1], times.at(-1)].map(Math.round)
  )
  await w.waitForTimeout(15000)
  await sample('settled')
  if (count > 180) {
    const session = await w.context().newCDPSession(w)
    await session.send('HeapProfiler.collectGarbage')
    console.log('objects after collection', await session.send('Memory.getDOMCounters'))
    await sample('after renderer GC')
    await session.detach()
  }
} finally {
  if (app) await app.close()
  await rm(dir, { recursive: true, force: true })
}

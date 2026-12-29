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

  await w.locator('.rail [title="Настройки"]').click()
  await w.getByText('Внешний вид', { exact: true }).click()
  await w.getByLabel('Основной цвет · Графит').click()
  await w.locator('.accentPalette button:last-child[aria-pressed=true]').waitFor()
  assert.equal(await w.locator('.accentPalette button').evaluateAll(nodes=>new Set(nodes.map(n=>n.offsetTop)).size),1)
  await w.locator('.setting:has(.accentPalette)').screenshot({path:'out/graphite-palette.png'})
  assert.equal(await w.locator('.outlinePalette').count(),0)
  await w.keyboard.press('Escape')
  await w.locator('.profile').first().click()
  await w.locator('.folderContour').waitFor()
  await w.waitForTimeout(380)
  await w.screenshot({path:'out/rail58.png',clip:{x:0,y:40,width:125,height:325}})
  const gap = await w.locator('.outlineBase').evaluate(el=>el.closest('.rail').getBoundingClientRect().right-el.getBoundingClientRect().x)
  console.log('Selection bar offset',gap)
  assert.ok(Math.abs(gap)<1)
  const colors = Object.keys((await import('../app/accents.cjs')).default)
  for (const theme of ['dark','light']) {
    await w.evaluate(value => window.glom.invoke('setting',{key:'theme',value}),theme)
    await w.locator('html[data-theme="'+theme+'"]').waitFor()
    for (const hex of [...colors, colors[0]]) {
      await w.evaluate(value => window.glom.invoke('setting',{key:'accent',value}),hex)
      await w.waitForFunction(value=>document.querySelector('.app').style.getPropertyValue('--accent')===value,hex)
      const rgb = hex.slice(1).match(/../g).map(c=>parseInt(c,16))
      assert.equal(await w.locator('.folderContour .outlineBase').evaluate(el=>getComputedStyle(el).stroke),'rgb('+rgb.join(', ')+')')
      const mark = w.locator('.chrome .brandMark')
      assert.equal(await mark.evaluate(el => getComputedStyle(el).backgroundColor), 'rgba(0, 0, 0, 0)')
      assert.equal(await mark.locator('path').evaluate(el => getComputedStyle(el).fill), 'rgb('+rgb.join(', ')+')')
      assert.deepEqual(await mark.locator('path').evaluate(el =>
        [[2,2],[13,32],[30,25],[40,32],[17,56]].map(([x,y])=>el.isPointInFill(new DOMPoint(x,y)))
      ), [false,true,false,true,true])
      if (hex === '#52e4b7') await w.locator('.chrome .brand').screenshot({path:'out/title-'+theme+'.png'})
      const img = w.locator('.glom-orbit img')
      await img.evaluate(el=>el.decode())
      assert.ok(decodeURIComponent(await img.getAttribute('src')).includes(hex===colors[0]?'#c5fc38':hex))
      if(hex==='#9299a3')await w.locator('.start').screenshot({path:'out/brand-'+theme+'.png'})
    }
    console.log('PASS',theme,colors.length,'colors and lime reset')
  }
} finally {
  await app.close()
  await rm(dir, { recursive: true, force: true, maxRetries: 4 })
}

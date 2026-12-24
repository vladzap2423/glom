import { build } from 'esbuild'
import { mkdir, readFile, writeFile, copyFile } from 'node:fs/promises'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { icons } from './icons.mjs'
process.chdir(fileURLToPath(new URL('../', import.meta.url)))
const base = 'out/ui'
await mkdir(base, { recursive: true })
await icons()
await copyFile('../../macapp/Resources/Coast.png', base + '/coast.png')
const logos = await readFile('../../macapp/Sources/MessengerGlyph.swift', 'utf8')
for (const id of ['max', 'whatsapp', 'telegram']) {
  const svg = logos.split('let ' + id + 'Logo =')[1].match(/<svg[\s\S]*?<\/svg>/)[0]
  await writeFile(path.join(base, id + '.svg'), svg)
}
await copyFile('ui/index.html', base + '/index.html')
await copyFile('node_modules/opus-recorder/dist/encoderWorker.min.js', base + '/opus.js')
await build({
  entryPoints: ['ui/App.jsx'],
  bundle: true,
  external: ['coast.png'],
  format: 'iife',
  jsx: 'automatic',
  outfile: base + '/bundle.js',
  minify: true,
  target: 'chrome140',
  legalComments: 'external',
  define: { 'process.env.NODE_ENV': '"production"' },
})

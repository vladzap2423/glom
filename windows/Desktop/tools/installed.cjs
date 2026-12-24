'use strict'

// Electron treats app.asar as a directory. Hash its actual file bytes.
const fs = process.versions.electron ? require('original-fs') : require('node:fs')
const path = require('node:path')
const { createHash } = require('node:crypto')

// The Windows x64 0.9.27 staging directory is the reference, never a runtime dependency.
const archive = 'f463c0fa025a4873f9ee3a1b8934c2a67e905d87715d1f238daa416cc61cded9'
const native = {
  'pingvela-direct.exe': '627f126ebd70c7c54aba05c90f8c73770e8c8dc0a45d3a040e04201de06361ea',
  'telegram/msvcp140.dll': '0f885b509a685d2bbfa652fed26b5fb31d88fbdab0a978c641d1c7b8aa460aa9',
  'telegram/node.exe': 'f691be7921d1e32d13307f3ed4ef16958d2ea36b69586c5a51043cbd220ca825',
  'telegram/tdjson.dll': '32a08a95422315259654ef8857c2cebc419d8afa3795af105c84dcf778bf2501',
  'telegram/tdl.node': 'b43cb4a33abf2a7c5ea30f838f94e667d3ddef53669da6a7a6013eb130267322',
  'telegram/vcruntime140.dll': 'd5e4d9a3e835fa679450145d6a7d94e36573a509317111904d9b3712c30d9066',
  'telegram/vcruntime140_1.dll': '1f2d41c4aa5db0bc33ebf7b66d72943a817d7ce6cbe880502a9403823633093f',
}
const scripts = ['telegram/worker.cjs', 'telegram/transport.cjs', 'agents/stdio.cjs']

function verify(file, expected) {
  if (createHash('sha256').update(fs.readFileSync(file)).digest('hex') !== expected)
    throw Error('SHA-256')
}

function cleanup(dir) {
  try {
    fs.rmSync(dir, { recursive: true, force: true, maxRetries: 3 })
  } catch {
    console.warn('Закройте процессы разработки и удалите временный каталог out/dev-resources-*.')
  }
}

function stage(source, out) {
  let dir
  let current = 'app.asar'
  try {
    verify(path.join(source, current), archive)
    fs.mkdirSync(out, { recursive: true })
    dir = fs.mkdtempSync(path.join(out, 'dev-resources-'))
    for (const folder of ['telegram', 'voice', 'agents']) fs.mkdirSync(path.join(dir, folder))
    function copy(from, name, hash) {
      current = name
      const file = path.join(from, name)
      const target = path.join(dir, name)
      if (!fs.lstatSync(file).isFile()) throw Error('FILE')
      fs.copyFileSync(file, target, fs.constants.COPYFILE_EXCL)
      if (hash) verify(target, hash)
    }
    for (const [name, hash] of Object.entries(native)) copy(source, name, hash)
    for (const [name, hash] of Object.entries(require('../voice/checksums.json')))
      copy(source, 'voice/' + name, hash)
    for (const name of scripts) copy(path.resolve(__dirname, '..'), name)
    return dir
  } catch (error) {
    if (dir) cleanup(dir)
    const reason = error.message === 'SHA-256' ? 'не совпадает SHA-256' : error.code || 'ожидается файл'
    throw Error('Нужна стандартная установка PingVela 0.9.27 x64. Проверьте ' + current + ' (' + reason + ').')
  }
}

function prepareInstalled() {
  if (process.platform !== 'win32' || process.arch !== 'x64' || !process.env.LOCALAPPDATA)
    throw Error('Для start:installed нужна Windows x64 с переменной LOCALAPPDATA.')
  const source = path.join(process.env.LOCALAPPDATA, 'Programs', 'PingVela', 'resources')
  return stage(source, path.resolve(__dirname, '../out'))
}

module.exports = { prepareInstalled, stage, cleanup }

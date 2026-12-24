'use strict'
// Build on macOS or Windows with Node 22+, curl and bsdtar. Nothing installed at runtime.
const fs = require('node:fs')
const path = require('node:path')
const os = require('node:os')
const { createHash } = require('node:crypto')
const { execFileSync } = require('node:child_process')

const target = path.resolve(__dirname, '../../../releases/WinTelegram')
const stage = fs.mkdtempSync(path.join(os.tmpdir(), 'pingvela-td-'))
function fetchFile(name, url, hash) {
  const file = path.join(stage, name)
  execFileSync('curl', ['-fsSL', '--retry', '3', '--max-time', '180', '-o', file, url])
  if (createHash('sha256').update(fs.readFileSync(file)).digest('hex') !== hash) {
    throw Error('Integrity check failed for ' + name)
  }
  return file
}
function extract(archive, member, name) {
  const bytes = execFileSync('tar', ['-xOf', archive, member], { maxBuffer: 128 << 20 })
  if (!bytes.length) throw Error('Missing ' + member)
  fs.writeFileSync(path.resolve(target, name), bytes)
}

try {
  const node = fetchFile('node.zip', 'https://nodejs.org/dist/v22.24.0/node-v22.24.0-win-x64.zip',
    '4263b6f719b291ceec663d4416100e745429f3981e76eb97d362409e635e3366')
  const tdl = fetchFile('tdl.tgz', 'https://registry.npmjs.org/tdl/-/tdl-8.1.0.tgz',
    '348d303f3dafe31d4cc8df380bd0e12575283ff8cbf58994aaa6191fb24e2246')
  const telegram = fetchFile('td.tgz', 'https://registry.npmjs.org/@prebuilt-tdlib/win32-x64/-/win32-x64-0.1008072.0.tgz',
    '02d75e746ccf126f1c942472bd5279b5f9aeae77e6666623131f6afce22024f8')
  const runtime = fetchFile('runtime.exe',
    'https://download.visualstudio.microsoft.com/download/pr/ced55bd0-7b56-4221-832d-ba87f2f40e8c/CC0FF0EB1DC3F5188AE6300FAEF32BF5BEEBA4BDD6E8E445A9184072096B713B/VC_redist.x64.exe',
    'cc0ff0eb1dc3f5188ae6300faef32bf5beeba4bdd6e8e445a9184072096b713b')
  // Offsets and member names belong specifically to this SHA-pinned WiX bundle.
  const cab = path.join(stage, 'payload.cab')
  fs.writeFileSync(cab, fs.readFileSync(runtime).subarray(686152))
  fs.mkdirSync(target, { recursive: true })
  extract(cab, 'a12', path.join(stage, 'runtime.cab'))
  for (const name of ['msvcp140', 'vcruntime140', 'vcruntime140_1']) {
    extract(path.join(stage, 'runtime.cab'), name + '.dll_amd64', name + '.dll')
  }
  extract(node, 'node-v22.24.0-win-x64/node.exe', 'node.exe')
  extract(node, 'node-v22.24.0-win-x64/LICENSE', 'Node-LICENSE.txt')
  extract(tdl, 'package/prebuilds/win32-x64/tdl.node', 'tdl.node')
  extract(tdl, 'package/LICENSE', 'tdl-LICENSE.txt')
  extract(telegram, 'package/tdjson.dll', 'tdjson.dll')
  extract(telegram, 'package/LICENSE', 'prebuilt-tdlib-LICENSE.txt')
  const notices = [
    ['TDLib 1.8.72 © Telegram FZ-LLC', 'tdlib/td/ba53e6aefe05047ca11c476bfad519c5d580e7d5/LICENSE_1_0.txt',
      'c9bff75738922193e67fa726fa225535870d2aa1059f91452c411736284ad566'],
    ['OpenSSL © The OpenSSL Project Authors', 'openssl/openssl/openssl-3.5.0/LICENSE.txt',
      '7d5450cb2d142651b8afa315b5f238efc805dad827d91ba367d8516bc9d49e7a'],
    ['zlib', 'madler/zlib/v1.3.1/LICENSE', '845efc77857d485d91fb3e0b884aaa929368c717ae8186b66fe1ed2495753243']
  ]
  const licenses = notices.map(([label, url, hash]) => {
    const file = fetchFile(hash, 'https://raw.githubusercontent.com/' + url, hash)
    return label + '\n' + fs.readFileSync(file, 'utf8')
  })
  licenses.push('Microsoft Visual C++ 2022 x64 Runtime 14.44.35211 © Microsoft Corporation.\n' +
    'https://learn.microsoft.com/cpp/windows/redistributing-visual-cpp-files')
  fs.writeFileSync(path.join(target, 'THIRD-PARTY.txt'), licenses.join('\n\n'))
  for (const name of ['worker.cjs', 'transport.cjs']) {
    fs.copyFileSync(path.join(__dirname, name), path.join(target, name))
  }
} finally {
  fs.rmSync(stage, { recursive: true, force: true })
}

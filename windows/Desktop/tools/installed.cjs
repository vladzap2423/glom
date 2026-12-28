'use strict'

// Electron treats app.asar as a directory. Hash its actual file bytes.
const fs = process.versions.electron ? require('original-fs') : require('node:fs')
const path = require('node:path')
const { createHash } = require('node:crypto')

// The Windows x64 0.9.27 staging directory is the reference, never a runtime dependency.
const archive = 'f463c0fa025a4873f9ee3a1b8934c2a67e905d87715d1f238daa416cc61cded9'
const localArchive = '7168ccc0a76a73031cd554a4414fa408b285a7e2463f9f11153ea9db002a6c2c'
const archive29 = '3917ded22cffb210bb2946e08eaafd47e7f76181a2acb18aa3b37bb8de823b8d'
const direct29 = '80dd40c7dd71120f62e75d55a6edfaf230cd93792899d3327c995d1f8a5625b9'
const archive30 = '2a77e4359db402c70a70a1267545cc7c16a1c3ec5b743c1a053e4901d0a68b6d'
const direct30 = 'fcae5b86bf75f4bfdba970dc0a1e8230ce04a470fc98c5f567b86f1af9cec761'
const archive32 = '008822ee7efe70138ef791d859ed24bd7b734dee94be55d0cee7d3fa2b761569'
const direct32 = 'edcf97c8f9f0b5c41322f03ee412f0a3397e75dc750fd41da7dee87acd9bced6'
const archive34 = '1641acd81cf45a25a1e06fd4fd97de8504c0dd50801dda6230c525775a254655'
const archive35 = '0327025f051f5fb66c340ac26939cd2329399aeb8defaac437f36e04da4812fb'
const archive36 = '66aa07dcd947c34788e0e202f9211c7eec5e4153978586ebd8c7a212e33ee4c6'
const archive37 = 'ef99040a985cb85f2bacb9d47f50c8657357e2c019a77d9b0a4c23a2e4a39b93'
const archive38 = 'b997d265c71a59c9aaf7e7b101e0781463feede3803917a7e7ae1720f6d83cb7'
const archive45 = '99d295975fa58a5efbb701575614d8b79cd8412d461363a0bdead7625b8007d9'
const archive44 = 'a6f8bcb582365bbe72f3e431c0e2c048d1833db8fbb2483a39c75ececc29aaa7'
const archive43 = '54ae07c7841d1aa61905577f18acfc4b37543eda27a013eecd1eae8102b0cb46'
const archive42 = 'ac06435e0a2cd254320856f664b1d163c96c436b59971e6d1c2c696515b86097'
const archive41 = '3ac790faf6ea04e1c47b7194a8fab466618e3c658377cd8771976c65029635cb'
const archive40 = '072bd64e971bec44a4ec5f06efa6da8fb226ba7277b488ad87b8cab7ff62c3c8'
const archive39 = '6bfd512b7dbaaf17fed2da9454e7316ba7c8c19f2fe00a9c3287ca527ebfc906'
const direct45 = '53bdc5f618cb560eca0597574f586e129d6c30b0c0ba31da413557dcaacdb61b'
const direct44 = 'f73679eec5662b7d3021243f78bf772ec1b86752dcf73a14635c0aee7ba57a74'
const direct39 = 'db7c978eb059df50f616e5ac3b97630f3997b1cfc58dca03053671d51c8d2248'
const native = {
  'glom-direct.exe': '627f126ebd70c7c54aba05c90f8c73770e8c8dc0a45d3a040e04201de06361ea',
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
    const digest = createHash('sha256')
      .update(fs.readFileSync(path.join(source, current)))
      .digest('hex')
    if (
      ![
        archive,
        localArchive,
        archive29,
        archive30,
        archive32,
        archive34,
        archive35,
        archive36,
        archive37,
        archive38,
        archive39,
        archive40,
        archive41,
        archive42,
        archive43,
        archive44,
        archive45,
      ].includes(digest)
    )
      throw Error('SHA-256')
    fs.mkdirSync(out, { recursive: true })
    dir = fs.mkdtempSync(path.join(out, 'dev-resources-'))
    for (const folder of ['telegram', 'voice', 'agents']) fs.mkdirSync(path.join(dir, folder))
    function copy(from, name, hash) {
      current = name
      const file = path.join(from, name === 'glom-direct.exe' && !fs.existsSync(path.join(from, name)) ? 'pingvela-direct.exe' : name)
      const target = path.join(dir, name)
      if (!fs.lstatSync(file).isFile()) throw Error('FILE')
      fs.copyFileSync(file, target, fs.constants.COPYFILE_EXCL)
      if (hash) verify(target, hash)
    }
    for (const [name, hash] of Object.entries(native))
      copy(
        source,
        name,
        name === 'glom-direct.exe'
          ? ({
              [archive29]: direct29,
              [archive30]: direct30,
              [archive32]: direct32,
              [archive34]: direct32,
              [archive35]: direct32,
              [archive36]: direct32,
              [archive37]: direct32,
              [archive38]: direct32,
              [archive39]: direct39,
              [archive40]: direct39,
              [archive41]: direct39,
              [archive42]: direct39,
              [archive43]: direct39,
              [archive44]: direct44,
              [archive45]: direct45,
            }[digest] ?? hash)
          : hash
      )
    for (const [name, hash] of Object.entries(require('../voice/checksums.json')))
      copy(source, 'voice/' + name, hash)
    if (
      digest === localArchive ||
      digest === archive29 ||
      digest === archive30 ||
      digest === archive32 ||
      digest === archive34 ||
      digest === archive35 ||
      digest === archive36 ||
      digest === archive37 ||
      digest === archive38 ||
      digest === archive39 ||
      digest === archive40 ||
      digest === archive41 ||
      digest === archive42 ||
      digest === archive43 ||
      digest === archive44 ||
      digest === archive45
    ) {
      fs.mkdirSync(path.join(dir, 'voice-ru'))
      for (const [name, hash] of Object.entries(require('../voice/ru-checksums.json')))
        copy(source, 'voice-ru/' + name, hash)
    }
    for (const name of scripts) copy(path.resolve(__dirname, '..'), name)
    return dir
  } catch (error) {
    if (dir) cleanup(dir)
    const reason = error.message === 'SHA-256' ? 'не совпадает SHA-256' : error.code || 'ожидается файл'
    throw Error(
      'Нужна проверенная установка Glom 0.9.27–0.9.30 или 0.9.32, 0.9.34–0.9.45 x64. Проверьте ' +
        current +
        ' (' +
        reason +
        ').'
    )
  }
}

function prepareInstalled() {
  if (process.platform !== 'win32' || process.arch !== 'x64' || !process.env.LOCALAPPDATA)
    throw Error('Для start:installed нужна Windows x64 с переменной LOCALAPPDATA.')
  const programs = path.join(process.env.LOCALAPPDATA, 'Programs')
  const source = path.join(programs, fs.existsSync(path.join(programs, 'Glom')) ? 'Glom' : 'PingVela', 'resources')
  return stage(source, path.resolve(__dirname, '../out'))
}

module.exports = { prepareInstalled, stage, cleanup }

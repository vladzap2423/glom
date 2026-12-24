import { mkdir, readFile, writeFile } from 'node:fs/promises'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import pngToIco from 'png-to-ico'
import sharp from 'sharp'

const root = fileURLToPath(new URL('../', import.meta.url))

// macOS icon containers include native PNG representations. Choose the 512px
// image rather than rasterizing a small Finder thumbnail on another platform.
function png512(bytes) {
  if (bytes.toString('ascii', 0, 4) !== 'icns' || bytes.readUInt32BE(4) !== bytes.length) {
    throw Error('Повреждён контейнер значка PingVela')
  }
  for (let offset = 8; offset < bytes.length;) {
    const length = bytes.readUInt32BE(offset + 4)
    if (length < 8 || offset + length > bytes.length) throw Error('Неверная длина записи ICNS')
    const kind = bytes.toString('ascii', offset, offset + 4)
    const png = bytes.subarray(offset + 8, offset + length)
    if (
      ['ic09', 'ic14'].includes(kind) &&
      png.readUInt32BE(0) === 0x89504e47 &&
      png.readUInt32BE(16) === 512 &&
      png.readUInt32BE(20) === 512
    )
      return png
    offset += length
  }
  throw Error('В PingVela.icns отсутствует значок PNG 512×512')
}

export async function icons() {
  const png = png512(await readFile(path.resolve(root, '../../macapp/Resources/PingVela.icns')))
  const out = path.join(root, 'out')
  await mkdir(path.join(out, 'ui'), { recursive: true })
  const sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256]
  const layers = await Promise.all(sizes.map((size) => sharp(png).resize(size).png().toBuffer()))
  await writeFile(path.join(out, 'ui', 'icon.png'), png)
  await writeFile(path.join(out, 'PingVela.ico'), await pngToIco(layers))
}

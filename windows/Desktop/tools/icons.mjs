import { mkdir, readFile, writeFile } from 'node:fs/promises'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import pngToIco from 'png-to-ico'
import sharp from 'sharp'

const root = fileURLToPath(new URL('../', import.meta.url))

export async function icons() {
  const png = await sharp(path.join(root, 'ui/brand/app.svg')).resize(512).png().toBuffer()
  const out = path.join(root, 'out')
  await mkdir(path.join(out, 'ui'), { recursive: true })
  const sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256]
  const layers = await Promise.all(sizes.map((size) => sharp(png).resize(size).png().toBuffer()))
  await writeFile(path.join(out, 'ui', 'icon.png'), png)
  await writeFile(path.join(out, 'Glom.ico'), await pngToIco(layers))
}

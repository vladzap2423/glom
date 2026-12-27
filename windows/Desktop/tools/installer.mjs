import { execFile } from 'node:child_process'
import { access, mkdir, mkdtemp, readdir, rm, writeFile } from 'node:fs/promises'
import { homedir, tmpdir } from 'node:os'
import path from 'node:path'
import { promisify } from 'node:util'
import { fileURLToPath } from 'node:url'

const run = promisify(execFile)
const script = fileURLToPath(new URL('./installer.nsi', import.meta.url))

async function cached(prefix, file) {
  const cache =
    process.env.ELECTRON_BUILDER_CACHE || path.join(homedir(), 'Library/Caches/electron-builder')
  const entries = (await readdir(cache, { withFileTypes: true }))
    .filter((item) => item.isDirectory() && item.name.startsWith(prefix))
    .map((item) => item.name)
    .sort()
    .reverse()
  for (const entry of entries) {
    const root = path.join(cache, entry)
    for (const dir of [root, ...(await readdir(root)).map((name) => path.join(root, name))]) {
      try {
        await access(path.join(dir, file))
        return dir
      } catch {
        // The cache also contains archives and download metadata.
      }
    }
  }
  throw new Error('В кэше electron-builder отсутствует ' + file)
}

// Generate the delete list from the package, never from the user's directory.
// Directory removal is non-recursive and succeeds only when empty.
async function removalList(dir, prefix = '$RemoveFrom') {
  const commands = []
  for (const entry of await readdir(dir, { withFileTypes: true })) {
    if (/[\r\n"\\$*?]/.test(entry.name)) throw new Error('Недопустимое имя файла в пакете')
    const file = prefix + '\\' + entry.name
    if (entry.isDirectory()) {
      commands.push(await removalList(path.join(dir, entry.name), file), 'RMDir "' + file + '"')
    } else if (entry.isFile()) {
      commands.push('Delete "' + file + '"')
    } else {
      throw new Error('В пакете установки допускаются только файлы и папки')
    }
  }
  return commands.join('\n')
}

export async function installer({ dir, version, output, icon, omittedLocales = [], delta }) {
  if (!/^\d+\.\d+\.\d+$/.test(version)) throw new Error('Недопустимая версия PingVela')
  for (const file of [dir, icon, output]) {
    if (!path.isAbsolute(file) || /[\r\n"$]/.test(file)) throw new Error('Недопустимый путь NSIS')
  }
  if (!path.relative(dir, output).startsWith('..' + path.sep)) {
    throw new Error('Сохраните установщик вне пакета приложения')
  }
  const nsis = process.env.NSISDIR || (await cached('nsis-3.', 'mac/makensis'))
  const plugins =
    process.env.NSIS_PLUGINSDIR ||
    path.join(await cached('nsis-resources-', 'plugins/x86-unicode/nsProcess.dll'), 'plugins/x86-unicode')
  await Promise.all([
    access(path.join(dir, 'PingVela.exe')),
    access(icon),
    access(path.join(plugins, 'nsProcess.dll')),
  ])
  await mkdir(path.dirname(output), { recursive: true })
  const temp = await mkdtemp(path.join(tmpdir(), 'pv-nsis-'))
  try {
    const list = path.join(temp, 'files.nsh')
    const previous = omittedLocales.map((name) => {
      if (!/^[a-zA-Z0-9-]+\.pak$/.test(name)) throw new Error('Недопустимое имя языкового пакета')
      return 'Delete "$RemoveFrom\\locales\\' + name + '"'
    })
    await writeFile(list, [...previous, await removalList(dir)].join('\n'), 'utf8')
    const defines = {
      APPDIR: dir,
      VERSION: version,
      OUTPUT: output,
      ICON: icon,
      PLUGINS: plugins,
      LIST: list,
    }
    if (delta) {
      if (
        !/^\d+\.\d+\.\d+$/.test(delta.from) ||
        [delta.helper, delta.patch].some((file) => !path.isAbsolute(file) || /[\r\n"$]/.test(file))
      )
        throw Error('Invalid delta')
      Object.assign(defines, {
        DELTA_FROM: delta.from,
        DELTA_PATCH: delta.patch,
        DELTA_HELPER: delta.helper,
      })
    }
    const windows = process.platform === 'win32'
    if (windows) defines.PV_WINDOWS_HOST = '1'
    const args = Object.entries(defines).map(
      ([name, value]) => (windows ? '/D' : '-D') + name + '=' + value
    )
    await run(
      path.join(nsis, windows ? 'Bin/makensis.exe' : 'mac/makensis'),
      [windows ? '/V2' : '-V2', windows ? '/INPUTCHARSET' : '-INPUTCHARSET', 'UTF8', ...args, script],
      {
        env: { ...process.env, NSISDIR: nsis },
      }
    )
    await access(output)
  } finally {
    await rm(temp, { recursive: true, force: true })
  }
}

import { mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { PingVelaError } from "@pingvela/sdk";
import formats from "../tricore/media.cjs";
import content from "../tricore/content.cjs";

export const uploadLimit = Math.ceil(content.maxBytes / 3) * 4 + 65536;
export function fileName(name) {
  return typeof name === "string" && name.length <= 160 && Buffer.byteLength(name) <= 240 &&
    !/[\x00-\x1f<>:"/\\|?*\u202a-\u202e\u2066-\u2069]/u.test(name) &&
    !/^(?:con|prn|aux|nul|com[1-9]|lpt[1-9])(?:\.|$)/i.test(name) &&
    !/^[. ]|[. ]$/.test(name) && name.length > 0;
}

export async function upload(core, { key, name, base64, caption, reply, kind, duration }) {
  if (base64.length > uploadLimit - 65536) throw new PingVelaError("TOO_LARGE", 413);
  const bytes = Buffer.from(base64, "base64");
  if (!bytes.length || bytes.toString("base64") !== base64) throw new PingVelaError("INVALID_INPUT", 400);
  let info;
  try { info = formats.media(name, kind, duration); }
  catch { throw new PingVelaError("INVALID_MEDIA", 400); }
  if (info.kind === "voice" && !formats.checkVoice(bytes)) throw new PingVelaError("INVALID_VOICE", 400);
  if (["sticker","animation"].includes(info.kind)) {
    try { formats.validateUpload(bytes,info.kind,caption ?? ""); }
    catch { throw new PingVelaError("INVALID_MEDIA",400); }
  }
  const dir = await mkdtemp(join(tmpdir(), "pingvela-upload-"));
  try {
    const file = join(dir, name);
    await writeFile(file, bytes, { mode: 0o600, flag: "wx" });
    const { note } = await core.action("upload", { k: key, file, caption, reply, kind: info.kind, duration: info.duration });
    return { note };
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}

export async function album(core, key, files) {
  const dir = await mkdtemp(join(tmpdir(), "pingvela-album-"));
  try {
    let total = 0;
    const paths = [];
    for (const { name, base64 } of files) {
      if (!fileName(name) || base64.length > uploadLimit - 65536) throw new PingVelaError("INVALID_INPUT",400);
      const bytes = Buffer.from(base64,"base64");
      if (!bytes.length || bytes.toString("base64") !== base64) throw new PingVelaError("INVALID_INPUT",400);
      total += bytes.length;
      if (total > content.maxBytes) throw new PingVelaError("TOO_LARGE",413);
      const path = join(dir, paths.length + "-" + name);
      await writeFile(path,bytes,{mode:0o600,flag:"wx"});
      paths.push(path);
    }
    return await core.command(key,{op:"sendAlbum",files:paths});
  } finally { await rm(dir,{recursive:true,force:true}); }
}

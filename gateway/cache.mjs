import { LRUCache } from "lru-cache";

// A new slot or a reopened database always has a distinct core object.
// Never cache files across changes, including edits, deletions and local logout.
const caches = new WeakMap();
export async function media(core, op, {key,id,index}) {
  const request = () => core.action(op,{k:key,id,index});
  if (!core.store?.db?.prepare) return request();
  let cache = caches.get(core);
  if (!cache) {
    cache = {
      version: core.store.db.prepare("select data_version,total_changes() as local from pragma_data_version"),
      entries: new LRUCache({ max:128, maxSize:8*1024*1024, sizeCalculation:bytes=>bytes.length, ttl:60000 }),
      loading: new Map(),
    };
    caches.set(core,cache);
  }
  const version = JSON.stringify(cache.version.get());
  if (version !== cache.last) {
    cache.entries.clear();
    cache.last = version;
  }
  const name = JSON.stringify([version,op,key,id,index]);
  const hit = cache.entries.get(name);
  if (hit) return hit;
  if (!cache.loading.has(name)) {
    const load = Promise.resolve().then(request).then(bytes=>{
      if (bytes?.length && cache.last === version) cache.entries.set(name,bytes);
      return bytes;
    }).finally(()=>cache.loading.delete(name));
    cache.loading.set(name,load);
  }
  return cache.loading.get(name);
}

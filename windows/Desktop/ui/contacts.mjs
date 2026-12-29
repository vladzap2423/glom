// Match only provider-supplied international numbers, never display names, LIDs or account phones.
export function phone(c) {
  const jid = c.p.source === 'WhatsApp' && /^([1-9]\d{6,14})@s\.whatsapp\.net$/.exec(c.id)
  const digits = String(jid ? jid[1] : c.contactPhone || '').replace(/[ ()-]/g, '')
  return /^\+?[1-9]\d{6,14}$/.test(digits) ? '+' + digits.replace(/^\+/, '') : ''
}
export function personal(c) {
  if (c.p.source === 'MAX' && c.pref?.directContact === true) return true
  if (c.personal != null) return c.personal === true
  return c.p.source === 'WhatsApp' && /@(s\.whatsapp\.net|lid)$/.test(c.id)
}
export const channels = (c) => c.channels || [c]
export const thread = (c) =>
  JSON.stringify(
    channels(c)
      .map((x) => x.key)
      .sort()
  )
export function contacts(rows, rules = {}, auto = true) {
  const groups = new Map(),
    numbers = new Map()
  for (const c of rows) {
    groups.set(c.key, [c])
    if (!personal(c) || !phone(c)) continue
    const n = phone(c)
    if (!numbers.has(n)) numbers.set(n, [])
    numbers.get(n).push(c)
  }
  const blocked = new Set((rules.blocked || []).map((pair) => JSON.stringify([...pair].sort())))
  function join(a, b) {
    const x = groups.get(a),
      y = groups.get(b)
    if (!x || !y || x === y) return
    const all = [...x, ...y]
    if (!all.every(personal) || new Set(all.map((c) => c.p.source)).size !== all.length) return
    if (all.some((c) => !!c.pref.archived !== !!x[0].pref.archived)) return
    if (x.some((i) => y.some((j) => blocked.has(JSON.stringify([i.key, j.key].sort()))))) return
    for (const c of all) groups.set(c.key, all)
  }
  for (const [a, b] of rules.manual || []) join(a, b)
  if (auto)
    for (const list of numbers.values()) {
      if (new Set(list.map((c) => c.p.source)).size !== list.length) continue
      for (const c of list) join(list[0].key, c.key)
    }
  return [...new Set(groups.values())].map((a) => {
    if (a.length === 1) return a[0]
    const latest = a.reduce((best, c) => (c.lastTime > best.lastTime ? c : best))
    a.sort((x, y) => x.key.localeCompare(y.key))
    return {
      ...a[0],
      channels: a,
      pref: { ...a[0].pref, favoriteRank: a.map(x=>x.pref.favoriteRank).filter(Number.isInteger).sort((a,b)=>a-b)[0], pinned: a.some(x => x.pref.pinned), favoriteFirst: a.some(x => x.pref.favoriteFirst) },
      preview: latest.preview,
      lastTime: latest.lastTime,
      unread: a.reduce((n, c) => n + (c.unread || 0), 0),
    }
  })
}

// Merge newest-first pages. Each service only receives its own cursor and original identifiers.
export async function combinedPage(list, input, load) {
  const before = input.before?.positions || {}
  const pages = await Promise.all(
    list.map(async (c) => {
      const params = { ...input, key: c.key }
      delete params.before
      if (before[c.key]) params.before = before[c.key]
      const rows = await load(c.slot, 'messages', params)
      return rows.map((raw) => ({ raw, channel: c.key }))
    })
  )
  const positions = { ...before }
  return pages
    .flat()
    .sort((a, b) => b.raw.time - a.raw.time || a.channel.localeCompare(b.channel))
    .slice(0, input.take)
    .map(({ raw, channel }) => {
      positions[channel] = raw.cursor
      return {
        ...raw,
        raw,
        channel,
        id: JSON.stringify([channel, raw.id]),
        reply: raw.reply ? JSON.stringify([channel, raw.reply]) : raw.reply,
        cursor: { ...raw.cursor, positions: { ...positions } },
      }
    })
}

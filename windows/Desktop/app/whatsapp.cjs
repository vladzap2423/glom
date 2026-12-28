'use strict'
const { check, forProfile } = require('./core.cjs')

// Keep provider rows intact for partial refreshes, receipts and message commands.
// Names, pictures and apparent phone numbers are never used as identity.
function conversations(a, raw) {
  const { p } = a
  const byKey = new Map(raw.map((c) => [c.key, c]))
  const previous = new Set(a.rows.map((c) => c.key))
  const pairs = new Map(),
    aliases = new Map(),
    rows = []
  function rank(c) {
    const pref = p.chats[c.key]
    return (
      (previous.has(c.key) ? 32 : 0) +
      (pref?.beacon ? 16 : 0) +
      (pref && !pref.until ? 8 : 0) +
      (c.nickname ? 4 : 0) +
      (c.id.endsWith('@lid') ? 1 : 0)
    )
  }
  for (const c of raw) {
    if (pairs.has(c.key) || aliases.has(c.key)) continue
    const peer = byKey.get(c.peerKey)
    if (c.id?.endsWith('@lid') && c.peerKey) {
      try {
        forProfile(p, c.peerKey)
        const jid = JSON.parse(c.peerKey)[2]
        if (/^[1-9][0-9]{6,14}@s[.]whatsapp[.]net$/.test(jid)) c.contactPhone = jid.split('@')[0]
      } catch {}
    }
    const personalPair =
      peer &&
      ((c.id?.endsWith('@lid') && peer.id?.endsWith('@s.whatsapp.net')) ||
        (peer.id?.endsWith('@lid') && c.id?.endsWith('@s.whatsapp.net')))
    if (!personalPair || peer.peerKey !== c.key) {
      const { peerKey, ...single } = c
      rows.push(single)
      continue
    }
    forProfile(p, c.key)
    forProfile(p, peer.key)
    const [main, other] = rank(c) > rank(peer) ? [c, peer] : [peer, c]
    const latest =
      (other.lastTime || 0) > (main.lastTime || 0) ||
      (other.lastTime === main.lastTime && other.lastSeq > main.lastSeq)
        ? other
        : main
    const x = main.unread || 0,
      y = other.unread || 0
    const { peerKey, ...primary } = main
    const merged = {
      ...primary,
      alternateKey: other.key,
      contactPhone: [main, other].find((x) => x.id.endsWith('@s.whatsapp.net')).id.split('@')[0],
      lastId: latest.lastId,
      lastTime: latest.lastTime,
      lastSeq: latest.lastSeq,
      preview: latest.preview,
      previewKind: latest.previewKind,
      nickname: main.nickname || other.nickname,
      unread: main.lastId && main.lastId === other.lastId ? Math.max(x, y) : x + y,
    }
    pairs.set(main.key, { main, other, merged })
    aliases.set(other.key, main.key)
    rows.push(merged)
  }
  a.rawRows = raw
  a.pairs = pairs
  a.aliases = aliases
  return rows.sort((a, b) => (b.lastTime || 0) - (a.lastTime || 0) || (b.lastSeq || 0) - (a.lastSeq || 0))
}

async function pairedCall(api, pair, op, input) {
  const { main, other, merged } = pair
  if (op === 'markRead') {
    check(input.lastId && input.lastId === merged.lastId, 'CHANGED_CHAT')
    // An explicit read is conditional on the displayed head of each address.
    for (const c of [main, other]) {
      if (!c.unread || !c.lastId) continue
      const result = await api.call(op, { ...input, key: c.key, lastId: c.lastId, peerKey: c.peerKey })
      if (result?.ok === false) return result
    }
    return { ok: true }
  }
  return api.call(op, { ...input, peerKey: other.key })
}
module.exports = { conversations, pairedCall }

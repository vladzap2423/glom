const { test } = require('node:test')
const assert = require('node:assert/strict')
const api = import('../ui/contacts.mjs')
const make = (source, key, contactPhone = '', personal = true) => ({
  p: { source },
  slot: source,
  key,
  id: key,
  personal,
  contactPhone,
  pref: {},
  unread: 2,
})
test('Only exact provider numbers group private conversations; manual links and exclusions override matches', async () => {
  const { contacts, phone } = await api
  const a = make('MAX', 'a', '+1 202 555 0147'),
    b = make('Telegram', 'b', '12025550147'),
    c = make('WhatsApp', '12025550147@s.whatsapp.net')
  assert.equal(contacts([a, b, c])[0].unread, 6)
  assert.equal(contacts([a, b, c], {}, false).length, 3)
  assert.equal(contacts([a, b], { blocked: [['b', 'a']] }).length, 2)
  assert.equal(contacts([a, b, { ...b, key: 'other' }]).length, 3)
  assert.equal(contacts([a, { ...b, personal: false }]).length, 2)
  assert.equal(contacts([a, { ...b, pref: { archived: true } }]).length, 2)
  assert.equal(phone({ ...c, id: '12025550147@lid' }), '')
  assert.equal(phone({ ...a, contactPhone: '', title: a.contactPhone }), '')
  assert.equal(contacts([a, { ...b, contactPhone: '' }], { manual: [['a', 'b']] }, false).length, 1)
})
test('Identical IDs and replies from two providers keep separate cursors across pages', async () => {
  const { combinedPage } = await api
  const list = [make('MAX', 'a'), make('Telegram', 'b')]
  const load = async (slot, op, { key, before, take }) => {
    assert.equal(slot, key === 'a' ? 'MAX' : 'Telegram')
    if (before) assert.equal(before.origin, key)
    return Array.from({ length: 6 }, (_, i) => ({
      id: String(i),
      reply: '7',
      time: 100 - i,
      cursor: { origin: key, row: i },
    }))
      .filter((x) => !before || x.cursor.row > before.row)
      .slice(0, take)
  }
  let before,
    all = []
  for (let i = 0; i < 4; i++) {
    const rows = await combinedPage(list, { take: 3, before }, load)
    all.push(...rows)
    before = rows.at(-1).cursor
  }
  assert.equal(new Set(all.map((x) => x.id)).size, 12)
  for (const x of all) assert.deepEqual(JSON.parse(x.reply), [x.channel, '7'])
})

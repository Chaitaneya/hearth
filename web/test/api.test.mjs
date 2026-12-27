// End-to-end API test: the real Worker (wrangler dev) talks to a fake Supabase that signs tokens like
// Supabase Auth does and forwards `rpc` calls to a real local Postgres with our migrations applied.
// Run through test/run-api.sh (it starts Postgres and sets PGHOST/PGPORT).
import { spawn } from 'node:child_process'
import { createServer } from 'node:net'
import { generateKeyPair, SignJWT } from 'jose'
import { CHRISTMAS_NOTE, withChristmasNote } from '../worker/christmas.ts'
import { configWithoutAi, psql, startFakeSupabase } from './fake-supabase.mjs'

const MOCK_PORT = 54400
// Any free port: a fixed one might belong to another project's server, and the tests would talk to that instead.
const WORKER_PORT = await new Promise((done) => {
  const s = createServer().listen(0, '127.0.0.1', () => { const { port } = s.address(); s.close(() => done(port)) })
})
const SECRET = 'sb_secret_test_only'
const API = `http://127.0.0.1:${WORKER_PORT}`

const fake = await startFakeSupabase({ port: MOCK_PORT, secret: SECRET })
const ISSUER = fake.issuer

// ── the Worker ──
const worker = spawn('npx', ['wrangler', 'dev', '--config', configWithoutAi('.'), '--port', String(WORKER_PORT), '--ip', '127.0.0.1',
  '--var', `SUPABASE_URL:http://127.0.0.1:${MOCK_PORT}`, '--var', `SUPABASE_SECRET_KEY:${SECRET}`, '--var', `GUARD_URL:http://127.0.0.1:${MOCK_PORT}/guard`,
  '--show-interactive-dev-session=false', '--test-scheduled'], {
  env: { ...process.env, WRANGLER_SEND_METRICS: 'false', CI: '1' },
  stdio: ['ignore', 'pipe', 'pipe'],
})
let log = ''
worker.stdout.on('data', (d) => (log += d))
worker.stderr.on('data', (d) => (log += d))

async function waitReady() {
  for (let i = 0; i < 120; i++) {
    try { await fetch(`${API}/api/nope`); return } catch { await new Promise((r) => setTimeout(r, 500)) }
  }
  throw new Error('wrangler dev did not start:\n' + log)
}

// ── tests ──
const token = fake.token

const get = (path, tok) => fetch(API + path, { headers: tok ? { authorization: `Bearer ${tok}` } : {} })
let passed = 0
async function check(label, fn) {
  try { await fn(); passed++; console.log('  ✓', label) } catch (e) { console.log('  ✗', label, '\n   ', e.message); process.exitCode = 1 }
}
function eq(a, b, what) { if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`${what}: expected ${JSON.stringify(b)}, got ${JSON.stringify(a)}`) }

try {
  await psql([], "insert into auth.users values ('00000000-0000-0000-0000-00000000000a', 'riya@example.com');")
  await waitReady()

  await check('health answers with kill-switch flags', async () => {
    const r = await get('/api/health'); eq(r.status, 200, 'status')
    const b = await r.json(); eq(b.ok, true, 'ok'); eq(b.flags.fire_full, false, 'fire_full')
    eq(r.headers.get('cache-control'), 'no-store', 'cache-control')
  })
  await check('unknown route is a JSON 404', async () => {
    const r = await get('/api/nope'); eq(r.status, 404, 'status'); eq((await r.json()).error, 'not_found', 'error')
  })
  await check('me without a token → 401', async () => {
    const r = await get('/api/me'); eq(r.status, 401, 'status'); eq((await r.json()).error, 'signed_out', 'error')
  })
  await check('me with a valid token creates the profile', async () => {
    const r = await get('/api/me', await token()); eq(r.status, 200, 'status')
    const b = await r.json(); eq(b.name, 'Riya Sharma', 'name'); eq(b.email, 'riya@example.com', 'email'); eq(b.circles, [], 'circles')
  })
  await check('token signed by another key → 401', async () => {
    const other = await generateKeyPair('ES256')
    eq((await get('/api/me', await token({}, { key: other.privateKey }))).status, 401, 'status')
  })
  await check('expired token → 401', async () => {
    eq((await get('/api/me', await token({}, { exp: Math.floor(Date.now() / 1000) - 60 }))).status, 401, 'status')
  })
  await check('token from another issuer → 401', async () => {
    eq((await get('/api/me', await token({}, { iss: 'https://evil.example/auth/v1' }))).status, 401, 'status')
  })
  await check('anonymous-user token → 401', async () => {
    eq((await get('/api/me', await token({ is_anonymous: true }))).status, 401, 'status')
  })
  await check('legacy HS256 token without the legacy secret → 401', async () => {
    const hs = await new SignJWT({ email: 'riya@example.com', aud: 'authenticated' }).setProtectedHeader({ alg: 'HS256' })
      .setSubject('00000000-0000-0000-0000-00000000000a').setIssuer(ISSUER).setExpirationTime('1h')
      .sign(new TextEncoder().encode('whatever-secret-that-is-long-enough-123'))
    eq((await get('/api/me', hs)).status, 401, 'status')
  })
  await check('set name', async () => {
    const r = await fetch(`${API}/api/me/name`, { method: 'POST', headers: { authorization: `Bearer ${await token()}`, 'content-type': 'application/json' }, body: JSON.stringify({ name: '  Riya ' }) })
    eq(r.status, 200, 'status'); eq((await r.json()).name, 'Riya', 'name')
  })
  await check('blank name → 400 name_required', async () => {
    const r = await fetch(`${API}/api/me/name`, { method: 'POST', headers: { authorization: `Bearer ${await token()}`, 'content-type': 'application/json' }, body: JSON.stringify({ name: '   ' }) })
    eq(r.status, 400, 'status'); eq((await r.json()).error, 'name_required', 'error')
  })
  await check('long name → 400 too_long with max', async () => {
    const r = await fetch(`${API}/api/me/name`, { method: 'POST', headers: { authorization: `Bearer ${await token()}`, 'content-type': 'application/json' }, body: JSON.stringify({ name: 'x'.repeat(41) }) })
    eq(r.status, 400, 'status'); const b = await r.json(); eq([b.error, b.max], ['too_long', 40], 'error')
  })
  await check('form posts are refused (JSON only)', async () => {
    const r = await fetch(`${API}/api/me/name`, { method: 'POST', headers: { authorization: `Bearer ${await token()}`, 'content-type': 'application/x-www-form-urlencoded' }, body: 'name=x' })
    eq(r.status, 415, 'status')
  })
  await check('name stays after a later Google sign-in with another name', async () => {
    const b = await (await get('/api/me', await token({ user_metadata: { full_name: 'Someone Else' } }))).json()
    eq(b.name, 'Riya', 'name')
  })

  // ───────── circles ─────────
  const ORG = { sub: '00000000-0000-0000-0000-00000000000b' }
  const STRANGER = { sub: '00000000-0000-0000-0000-00000000000c' }
  await psql([], `insert into auth.users values ('${ORG.sub}', 'olivia@example.com'), ('${STRANGER.sub}', 'sam@example.com');`)
  const orgTok = await token({ email: 'olivia@example.com', user_metadata: { full_name: 'Olivia' } }, ORG)
  const riyaTok = await token()
  const samTok = await token({ email: 'sam@example.com', user_metadata: { full_name: 'Sam' } }, STRANGER)
  await get('/api/me', orgTok); await get('/api/me', samTok)

  const send = (method, path, tok, body) => fetch(API + path, {
    method, headers: { ...(tok ? { authorization: `Bearer ${tok}` } : {}), ...(body ? { 'content-type': 'application/json' } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  })
  const post = (path, tok, body = {}) => send('POST', path, tok, body)
  const expectErr = async (r, status, error) => { const b = await r.json(); eq([r.status, b.error], [status, error], 'answer') ; return b }
  const inDays = (d) => new Date(Date.now() + d * 86400e3).toISOString()
  const circle = { name: 'College Gang', gifts: 2, exchange_at: inDays(12), timezone: 'Asia/Kolkata', budget_amount: 1000, budget_currency: 'inr', reveal: 'everyone' }
  let made, code

  await check('starting a circle needs sign-in', async () => expectErr(await post('/api/circles', null, circle), 401, 'signed_out'))
  await check('dates without a time zone are refused', async () =>
    expectErr(await post('/api/circles', orgTok, { ...circle, exchange_at: '2026-12-24' }), 400, 'bad_exchange_at'))
  await check('gifts must be a whole number', async () =>
    expectErr(await post('/api/circles', orgTok, { ...circle, gifts: '2' }), 400, 'bad_gifts'))
  await check('rude circle names are refused', async () => {
    const b = await expectErr(await post('/api/circles', orgTok, { ...circle, name: 'F*ck Office' }), 400, 'please_rephrase'); eq(b.field, 'name', 'field')
  })
  await check('start a circle', async () => {
    const r = await post('/api/circles', orgTok, circle); eq(r.status, 201, 'status')
    made = await r.json(); code = made.invite_code
    eq([made.name, made.gifts, made.budget_currency, made.members, made.organizer], ['College Gang', 2, 'INR', 1, 'Olivia'], 'card')
    if (!/^[a-z]+-[a-z]+-\d{4}$/.test(code)) throw new Error('code ' + code)
  })
  await check('anyone with the link sees a preview (nothing private)', async () => {
    const r = await get(`/api/invite/${code.toUpperCase()}`); eq(r.status, 200, 'status')
    const b = await r.json(); eq([b.name, b.organizer, b.members], ['College Gang', 'Olivia', 1], 'preview')
    if ('invite_code' in b || 'people' in b) throw new Error('preview leaks')
  })
  await check('made-up invite codes → 404', async () => {
    await expectErr(await get('/api/invite/nope-nope-0000'), 404, 'invite_not_found')
    await expectErr(await get('/api/invite/%3Cscript%3E'), 404, 'invite_not_found')
  })
  const joinUrl = () => `/api/invite/${code}/join`
  await check('wishlist links only to known shops', async () =>
    expectErr(await post(joinUrl(), riyaTok, { display_name: 'Riya', wishlist: 'https://amazon.in.evil.example/x' }), 400, 'unknown_shop'))
  await check('wishes with links are pointed to the wishlist box', async () =>
    expectErr(await post(joinUrl(), riyaTok, { display_name: 'Riya', wish: 'this one: amazon.in/dp/B0X' }), 400, 'wish_has_link'))
  await check('wishes with phone numbers are refused', async () =>
    expectErr(await post(joinUrl(), riyaTok, { display_name: 'Riya', wish: 'call me 98765 43210' }), 400, 'wish_has_contact'))
  await check('rude wishes are refused', async () => {
    const b = await expectErr(await post(joinUrl(), riyaTok, { display_name: 'Riya', wish: 'sh1t gift pls' }), 400, 'please_rephrase'); eq(b.field, 'wish', 'field')
  })
  await check('more than 3 chips → 400', async () =>
    expectErr(await post(joinUrl(), riyaTok, { display_name: 'Riya', likes: ['a', 'b', 'c', 'd'] }), 400, 'too_many_chips'))
  await check('join with a wish; pasted links become handles', async () => {
    const r = await post(joinUrl(), riyaTok, {
      display_name: ' Riya ', wish: 'a really good book', likes: ['coffee', ' plants ', 'coffee'], dislikes: ['candles'],
      wishlist: 'amazon.in/hz/wishlist/ls/ABC#top', linkedin: 'https://www.linkedin.com/in/riya-s/?utm=x', x: '@riya_s', instagram: 'instagram.com/riya.s/',
    })
    eq(r.status, 200, 'status'); const b = await r.json()
    eq([b.joined, b.circle.members], [true, 2], 'joined')
    eq([b.me.display_name, b.me.wish_status, b.me.likes, b.me.wishlist_url], ['Riya', 'ok', ['coffee', 'plants'], 'https://amazon.in/hz/wishlist/ls/ABC'], 'me')
    eq([b.me.linkedin, b.me.x, b.me.instagram], ['riya-s', 'riya_s', 'riya.s'], 'socials')
  })
  await check('joining again edits your answers', async () => {
    const b = await (await post(joinUrl(), riyaTok, { display_name: 'Riya S', wish: 'a cozy blanket' })).json()
    eq([b.joined, b.me.display_name, b.me.wish, b.me.linkedin, b.circle.members], [false, 'Riya S', 'a cozy blanket', null, 2], 'edited')
  })
  await check('organizer sees who joined, never wishes', async () => {
    const b = await (await get(`/api/circles/${made.id}`, orgTok)).json()
    eq([b.organizer, b.people.length, b.people[1].name, b.people[1].has_wish], [true, 2, 'Riya S', true], 'people')
    if (JSON.stringify(b.people).includes('blanket')) throw new Error('wish leaked to organizer')
  })
  await check('members see their own answers, not the people list', async () => {
    const b = await (await get(`/api/circles/${made.id}`, riyaTok)).json()
    eq([b.organizer, b.me.wish, 'people' in b], [false, 'a cozy blanket', false], 'member view')
  })
  await check('people outside the circle get a 404', async () => {
    await expectErr(await get(`/api/circles/${made.id}`, samTok), 404, 'not_found')
    await expectErr(await get('/api/circles/not-a-uuid', samTok), 404, 'not_found')
  })
  await check('only the organizer can change things', async () => {
    await expectErr(await post(`/api/circles/${made.id}/new-invite`, riyaTok), 403, 'not_organizer')
    await expectErr(await post(`/api/circles/${made.id}/settings`, riyaTok, circle), 403, 'not_organizer')
    await expectErr(await send('DELETE', `/api/circles/${made.id}`, samTok), 403, 'not_organizer')
  })
  await check('new link: the old one stops working', async () => {
    const b = await (await post(`/api/circles/${made.id}/new-invite`, orgTok)).json()
    if (!b.invite_code || b.invite_code === code) throw new Error('no new code')
    await expectErr(await get(`/api/invite/${code}`), 404, 'invite_not_found')
    code = b.invite_code
  })
  await check('organizer changes settings before the draw', async () => {
    const r = await post(`/api/circles/${made.id}/settings`, orgTok, { ...circle, name: 'College Gang 2026', reveal: 'both_agree', budget_amount: null, budget_currency: null })
    eq(r.status, 200, 'status'); const b = await r.json(); eq([b.name, b.reveal, b.budget_amount], ['College Gang 2026', 'both_agree', null], 'settings')
  })
  await check('wrong method → 405', async () => expectErr(await send('PUT', `/api/circles/${made.id}`, orgTok), 405, 'wrong_method'))
  await check('remove needs a real member id', async () =>
    expectErr(await post(`/api/circles/${made.id}/remove`, orgTok, { member: 'x' }), 400, 'bad_member'))
  await check('a member can leave', async () => {
    eq((await (await post(`/api/circles/${made.id}/leave`, riyaTok)).json()).left, true, 'left')
    eq((await (await get('/api/me', riyaTok)).json()).circles, [], 'my circles')
  })
  await check('the organizer cannot leave (delete instead)', async () =>
    expectErr(await post(`/api/circles/${made.id}/leave`, orgTok), 400, 'organizer_cannot_leave'))
  await check('organizer deletes the circle', async () => {
    eq((await (await send('DELETE', `/api/circles/${made.id}`, orgTok)).json()).deleted, true, 'deleted')
    await expectErr(await get(`/api/circles/${made.id}`, orgTok), 404, 'not_found')
  })

  // ───────── the draw and missions ─────────
  const DANI = { sub: '00000000-0000-0000-0000-00000000000d' }
  await psql([], `insert into auth.users values ('${DANI.sub}', 'dani@example.com');`)
  const daniTok = await token({ email: 'dani@example.com', user_metadata: { full_name: 'Dani' } }, DANI)
  await get('/api/me', daniTok)
  let lit
  await check('a circle of 3 with one gift each', async () => {
    const r = await post('/api/circles', orgTok, { ...circle, name: 'Fireside', gifts: 1 }); eq(r.status, 201, 'status')
    lit = await r.json()
    for (const [tok, name] of [[orgTok, 'Olivia'], [riyaTok, 'Riya'], [daniTok, 'Dani']]) {
      eq((await post(`/api/invite/${lit.invite_code}/join`, tok, { display_name: name, wish: `${name}'s wish` })).status, 200, 'join')
    }
  })
  await check('only the organizer lights the fire', async () =>
    expectErr(await post(`/api/circles/${lit.id}/draw`, riyaTok), 403, 'not_organizer'))
  await check('light the fire: names are drawn', async () => {
    const r = await post(`/api/circles/${lit.id}/draw`, orgTok); eq(r.status, 200, 'status'); eq((await r.json()).status, 'drawn', 'status')
  })
  await check('everyone gets one mission, never themselves, and nobody is picked twice', async () => {
    const giftees = []
    for (const [tok, name] of [[orgTok, 'Olivia'], [riyaTok, 'Riya'], [daniTok, 'Dani']]) {
      const b = await (await get('/api/missions', tok)).json()
      const c = b.find((x) => x.circle.id === lit.id)
      eq(c.missions.length, 1, `${name}'s missions`)
      const g = c.missions[0].giftee
      if (g.name === name) throw new Error(`${name} got themselves`)
      giftees.push(g.name)
    }
    eq(new Set(giftees).size, 3, 'everyone is somebody\'s giftee')
  })
  await check('a mission shows the wish, never who your Santa is', async () => {
    const b = await (await get('/api/missions', riyaTok)).json()
    const m = b.find((x) => x.circle.id === lit.id).missions[0]
    eq(m.giftee.wish, `${m.giftee.name}'s wish`, 'wish')
    if (JSON.stringify(b).includes('santa')) throw new Error('santa leaked')
  })
  await check('the organizer sees how many opened, not who has whom', async () => {
    eq((await post(`/api/missions/${lit.id}/open`, riyaTok, { loop: 1 })).status, 200, 'open')
    const b = await (await get(`/api/circles/${lit.id}`, orgTok)).json()
    eq([b.opened, b.can_redraw], [1, false], 'counts')
    if (JSON.stringify(b).includes('giftee')) throw new Error('assignments leaked')
  })
  await check('no drawing again once someone opened their mission', async () =>
    expectErr(await post(`/api/circles/${lit.id}/draw`, orgTok, { redraw: true }), 400, 'mission_opened'))
  await check('draw day: the 5-minute timer draws circles that are due', async () => {
    const r = await post('/api/circles', orgTok, { ...circle, name: 'Timer', gifts: 1 }); const c = await r.json()
    for (const [tok, name] of [[riyaTok, 'Riya'], [samTok, 'Sam']]) {
      eq((await post(`/api/invite/${c.invite_code}/join`, tok, { display_name: name })).status, 200, 'join')
    }
    await psql([], `update hearth.circles set draw_at = now() - interval '1 minute' where id = '${c.id}';`)
    eq((await fetch(`${API}/cdn-cgi/handler/scheduled?cron=*/5+*+*+*+*`)).status, 200, 'timer ran')
    for (let i = 0; i < 20; i++) {
      const b = await (await get(`/api/circles/${c.id}`, orgTok)).json()
      if (b.circle.status === 'drawn') return
      await new Promise((ok) => setTimeout(ok, 250))
    }
    throw new Error('not drawn by the timer')
  })

  // ───────── deeper: 2 gifts each, bad input, people outside, names ─────────
  const more = [['e', 'Esha'], ['f', 'Farid']]
  const toks = {}
  for (const [k, name] of more) {
    const sub = `00000000-0000-0000-0000-00000000000${k}`
    await psql([], `insert into auth.users values ('${sub}', '${k}@example.com');`)
    toks[name] = await token({ email: `${k}@example.com`, user_metadata: { full_name: name } }, { sub })
    await get('/api/me', toks[name])
  }
  const five = [['Olivia', orgTok], ['Riya', riyaTok], ['Dani', daniTok], ['Esha', toks.Esha], ['Farid', toks.Farid]]
  let pair
  await check('2 gifts each: 4 people can\'t draw yet', async () => {
    pair = await (await post('/api/circles', orgTok, { ...circle, name: 'Pairs', gifts: 2 })).json()
    for (const [name, tok] of five.slice(0, 4)) await post(`/api/invite/${pair.invite_code}/join`, tok, { display_name: name, wish: `${name}'s wish` })
    const b = await (await get(`/api/circles/${pair.id}`, orgTok)).json()
    eq(b.min_people, 5, 'min people')
    await expectErr(await post(`/api/circles/${pair.id}/draw`, orgTok), 400, 'not_enough_people')
  })
  await check('two people can\'t share a name in a circle', async () =>
    expectErr(await post(`/api/invite/${pair.invite_code}/join`, toks.Farid, { display_name: 'riya' }), 400, 'name_taken'))
  await check('2 gifts each with 5 people: 2 different giftees each, no swaps, nobody picked more than twice', async () => {
    await post(`/api/invite/${pair.invite_code}/join`, toks.Farid, { display_name: 'Farid' })
    eq((await post(`/api/circles/${pair.id}/draw`, orgTok)).status, 200, 'draw')
    const gives = {}
    const got = {}
    for (const [name, tok] of five) {
      const m = (await (await get('/api/missions', tok)).json()).find((x) => x.circle.id === pair.id).missions
      eq(m.length, 2, `${name}'s missions`)
      const names = m.map((x) => x.giftee.name)
      if (names.includes(name) || names[0] === names[1]) throw new Error(`${name} got ${names}`)
      gives[name] = names
      for (const n of names) got[n] = (got[n] ?? 0) + 1
    }
    for (const [a, list] of Object.entries(gives)) for (const b of list) if (gives[b].includes(a)) throw new Error(`${a} and ${b} have each other`)
    eq(Object.values(got).sort(), [2, 2, 2, 2, 2], 'everyone gets exactly 2 gifts')
  })
  await check('the invite shows the circle is drawn', async () => {
    eq((await (await get(`/api/invite/${pair.invite_code}`)).json()).status, 'drawn', 'preview status')
  })
  await check('settings are locked after the draw', async () =>
    expectErr(await post(`/api/circles/${pair.id}/settings`, orgTok, { ...circle, name: 'Pairs', gifts: 1 }), 400, 'circle_drawn'))
  await check('draw again works while nobody has opened, and stays valid', async () => {
    eq((await post(`/api/circles/${pair.id}/draw`, orgTok, { redraw: true })).status, 200, 'redraw')
    const m = (await (await get('/api/missions', riyaTok)).json()).find((x) => x.circle.id === pair.id).missions
    eq(m.length, 2, 'still 2 missions')
  })
  await check('bad input to the draw and missions is refused clearly', async () => {
    await expectErr(await post('/api/circles/not-a-circle/draw', orgTok), 404, 'not_found')
    await expectErr(await post(`/api/circles/${pair.id}/draw`, orgTok, { redraw: 'yes' }), 400, 'bad_redraw')
    for (const loop of [0, 4, '1', 1.5]) await expectErr(await post(`/api/missions/${pair.id}/open`, riyaTok, { loop }), 400, 'bad_loop')
    await expectErr(await post(`/api/missions/${pair.id}/open`, samTok, { loop: 1 }), 404, 'not_found')
    const r = await fetch(`${API}/api/circles/${pair.id}/draw`, { method: 'POST', headers: { authorization: `Bearer ${orgTok}`, 'content-type': 'text/plain' }, body: '{}' })
    eq(r.status, 415, 'json only')
  })
  await check('missions need sign-in; someone in no drawn circle gets an empty list', async () => {
    await expectErr(await get('/api/missions'), 401, 'signed_out')
    const sub = '00000000-0000-0000-0000-00000000001a'
    await psql([], `insert into auth.users values ('${sub}', 'gus@example.com');`)
    const gus = await token({ email: 'gus@example.com', user_metadata: { full_name: 'Gus' } }, { sub })
    await get('/api/me', gus)
    eq(await (await get('/api/missions', gus)).json(), [], 'empty')
  })
  await check('the timer with nothing due is quiet', async () => {
    eq((await fetch(`${API}/cdn-cgi/handler/scheduled?cron=*/5+*+*+*+*`)).status, 200, 'timer ran')
  })

  // ───────── after the draw: late joins, wishes, leaving ─────────
  const missionsOf = async (tok, id) => ((await (await get('/api/missions', tok)).json()).find((x) => x.circle.id === id) ?? { missions: [] }).missions
  await check('a latecomer joins a drawn circle and is slotted in; opened missions stay as they were', async () => {
    const riyaBefore = (await missionsOf(riyaTok, lit.id))[0].giftee.name
    const r = await post(`/api/invite/${lit.invite_code}/join`, toks.Esha, { display_name: 'Esha', wish: 'tea' })
    eq(r.status, 200, 'status'); const b = await r.json(); eq([b.late, b.joined], [true, true], 'late')
    eq((await missionsOf(toks.Esha, lit.id)).length, 1, 'Esha has a mission')
    eq((await missionsOf(riyaTok, lit.id))[0].giftee.name, riyaBefore, 'Riya (opened) keeps hers')
    const all = []
    for (const tok of [orgTok, riyaTok, daniTok, toks.Esha]) all.push((await missionsOf(tok, lit.id))[0].giftee.name)
    eq(new Set(all).size, 4, 'everyone is gifted exactly once')
  })
  await check('a wish written after the draw reaches the Santa', async () => {
    eq((await post(`/api/invite/${lit.invite_code}/join`, daniTok, { display_name: 'Dani', wish: 'a new wish after the draw' })).status, 200, 'save')
    let seen = false
    for (const tok of [orgTok, riyaTok, toks.Esha]) {
      const m = (await missionsOf(tok, lit.id))[0]
      if (m.giftee.name === 'Dani') { eq(m.giftee.wish, 'a new wish after the draw', 'wish'); seen = true }
    }
    if (!seen) throw new Error('nobody has Dani')
  })
  await check('leaving after the draw mends the loop (nobody left out)', async () => {
    eq((await post(`/api/circles/${lit.id}/leave`, toks.Esha)).status, 200, 'leave')
    eq((await missionsOf(toks.Esha, lit.id)).length, 0, 'Esha has no mission now')
    const all = []
    for (const tok of [orgTok, riyaTok, daniTok]) all.push((await missionsOf(tok, lit.id))[0].giftee.name)
    eq(new Set(all).size, 3, 'everyone is gifted exactly once')
    if (all.includes('Esha')) throw new Error('someone still gifts Esha')
  })
  await check('a circle at its minimum size can\'t lose anyone', async () => {
    await expectErr(await post(`/api/circles/${lit.id}/leave`, daniTok), 400, 'circle_too_small')
    await expectErr(await post(`/api/circles/${lit.id}/remove`, orgTok, { member: '00000000-0000-0000-0000-00000000000d' }), 400, 'circle_too_small')
  })
  await check('the organizer can remove someone after the draw (loops mended)', async () => {
    eq((await post(`/api/invite/${pair.invite_code}/join`, samTok, { display_name: 'Sam' })).status, 200, 'Sam joins late')
    eq((await post(`/api/circles/${pair.id}/remove`, orgTok, { member: '00000000-0000-0000-0000-00000000000c' })).status, 200, 'remove')
    eq((await missionsOf(samTok, pair.id)).length, 0, 'Sam has no missions')
    const got = {}
    for (const [, tok] of five) for (const m of await missionsOf(tok, pair.id)) got[m.giftee.name] = (got[m.giftee.name] ?? 0) + 1
    eq(Object.values(got).sort(), [2, 2, 2, 2, 2], 'everyone still gets exactly 2 gifts')
  })
  await check('health shows when the season ends', async () => {
    const b = await (await get('/api/health')).json()
    if (!String(b.flags.season_ends).startsWith('2027-01-15')) throw new Error(`season_ends: ${b.flags.season_ends}`)
  })

  // ───────── Connect my Mac ─────────
  const dev = (method, path, token, body) => fetch(API + path, {
    method, headers: { ...(token ? { authorization: `Device ${token}` } : {}), ...(body ? { 'content-type': 'application/json' } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  })
  let macToken, connect
  await check('connecting needs sign-in on the website', async () => expectErr(await post('/api/connect/start', null), 401, 'signed_out'))
  await check('the website gets a code and a hearth:// link', async () => {
    const r = await post('/api/connect/start', orgTok); eq(r.status, 200, 'status'); connect = await r.json()
    if (!/^[0-9A-HJKMNP-TV-Z]{4}-[0-9A-HJKMNP-TV-Z]{4}$/.test(connect.code)) throw new Error('code ' + connect.code)
    eq(connect.link, `hearth://connect?code=${connect.code.replace('-', '')}`, 'link')
  })
  await check('the Mac trades the code (typed sloppily) for a key', async () => {
    const r = await dev('POST', '/api/connect/finish', null, { code: ` ${connect.code.toLowerCase()} `, label: 'Olivia’s MacBook Air' })
    eq(r.status, 200, 'status'); const b = await r.json()
    if (!/^[A-Za-z0-9_-]{43}$/.test(b.token)) throw new Error('token ' + b.token)
    eq(b.name, 'Olivia', 'name'); macToken = b.token
  })
  await check('a code works once; nonsense codes are refused', async () => {
    await expectErr(await dev('POST', '/api/connect/finish', null, { code: connect.code }), 400, 'code_invalid')
    await expectErr(await dev('POST', '/api/connect/finish', null, { code: 'nope' }), 400, 'code_invalid')
  })
  let synced
  await check('the Mac syncs: name, circles, missions (only its own)', async () => {
    await expectErr(await dev('GET', '/api/device/sync'), 401, 'device_unknown')
    await expectErr(await dev('GET', '/api/device/sync', 'x'.repeat(43)), 401, 'device_unknown')
    const r = await dev('GET', '/api/device/sync', macToken); eq(r.status, 200, 'status'); synced = await r.json()
    eq(synced.name, 'Olivia', 'name')
    if (!synced.circles.length || !synced.missions.length) throw new Error('nothing synced')
    if (JSON.stringify(synced).includes('santa')) throw new Error('santa leaked')
  })
  await check('opening a mission on the Mac counts as opened', async () => {
    const m = synced.missions.find((x) => x.missions.some((y) => !y.opened))
    const loop = m.missions.find((y) => !y.opened).loop
    eq((await dev('POST', '/api/device/open', macToken, { circle: m.circle.id, loop })).status, 200, 'open')
    const again = await (await dev('GET', '/api/device/sync', macToken)).json()
    eq(again.missions.find((x) => x.circle.id === m.circle.id).missions.find((y) => y.loop === loop).opened, true, 'opened')
  })
  await check('the website lists your Macs and can disconnect one', async () => {
    const list = await (await get('/api/devices', orgTok)).json()
    eq([list.length, list[0].label], [1, 'Olivia’s MacBook Air'], 'list')
    eq((await get('/api/devices', riyaTok)).status, 200, 'others see their own (empty) list')
    eq((await post(`/api/devices/${list[0].id}/revoke`, orgTok)).status, 200, 'revoke')
    await expectErr(await dev('GET', '/api/device/sync', macToken), 401, 'device_unknown')
  })
  await check('a Mac can disconnect itself', async () => {
    const c = await (await post('/api/connect/start', orgTok)).json()
    const t2 = (await (await dev('POST', '/api/connect/finish', null, { code: c.code })).json()).token
    eq((await dev('POST', '/api/device/disconnect', t2)).status, 200, 'disconnect')
    await expectErr(await dev('GET', '/api/device/sync', t2), 401, 'device_unknown')
  })
  // ───────── the reveal ─────────
  const entryOf = async (tok, id) => (await (await get('/api/missions', tok)).json()).find((x) => x.circle.id === id)
  const three = [['Olivia', orgTok], ['Riya', riyaTok], ['Dani', daniTok]]
  await check('only the organizer reveals early; not before the draw', async () => {
    await expectErr(await post(`/api/circles/${lit.id}/reveal`, riyaTok), 403, 'not_organizer')
    const open = await (await post('/api/circles', orgTok, { ...circle, name: 'Not yet', gifts: 1 })).json()
    await expectErr(await post(`/api/circles/${open.id}/reveal`, orgTok), 400, 'not_drawn')
    await expectErr(await post('/api/circles/not-a-circle/reveal', orgTok), 404, 'not_found')
  })
  await check('before the reveal nobody sees their Santa', async () => {
    for (const [, tok] of three) if ('santas' in await entryOf(tok, lit.id)) throw new Error('santas before the reveal')
  })
  await check('Reveal now: everyone sees exactly their own Santa', async () => {
    const r = await post(`/api/circles/${lit.id}/reveal`, orgTok); eq(r.status, 200, 'status')
    const c = await r.json(); eq(c.status, 'revealed', 'status'); if (!c.revealed_at) throw new Error('no revealed_at')
    const giftOf = {}, santaOf = {}
    for (const [name, tok] of three) {
      const e = await entryOf(tok, lit.id)
      giftOf[name] = e.missions[0].giftee.name
      eq(e.santas.length, 1, `${name}'s santas`)
      santaOf[name] = e.santas[0].name
      eq(e.chose_mystery, false, 'chose_mystery')
    }
    for (const [name] of three) eq(giftOf[santaOf[name]], name, `${name}'s Santa really gifts ${name}`)
  })
  await check('revealing twice says so', async () =>
    expectErr(await post(`/api/circles/${lit.id}/reveal`, orgTok), 400, 'already_revealed'))
  await check('after the reveal nobody leaves or is removed', async () => {
    await expectErr(await post(`/api/circles/${lit.id}/leave`, riyaTok), 400, 'exchange_over')
    await expectErr(await post(`/api/circles/${lit.id}/remove`, orgTok, { member: '00000000-0000-0000-0000-00000000000d' }), 400, 'exchange_over')
  })
  await check('only if both say yes: names show only for pairs who both agreed', async () => {
    const c = await (await post('/api/circles', orgTok, { ...circle, name: 'Both yes', gifts: 1, reveal: 'both_agree' })).json()
    for (const [name, tok, ok] of [['Olivia', orgTok, true], ['Riya', riyaTok, true], ['Dani', daniTok, false]]) {
      eq((await post(`/api/invite/${c.invite_code}/join`, tok, { display_name: name, reveal_ok: ok })).status, 200, 'join')
    }
    eq((await post(`/api/circles/${c.id}/draw`, orgTok)).status, 200, 'draw')
    eq((await post(`/api/circles/${c.id}/reveal`, orgTok)).status, 200, 'reveal')
    const seen = []
    for (const [name, tok] of three) {
      const e = await entryOf(tok, c.id)
      if (e.santas[0].name) seen.push(name)
      else eq(e.santas[0].hidden, true, 'hidden')
      eq(e.chose_mystery, name === 'Dani', `${name} chose_mystery`)
      if (JSON.stringify(e).includes('reveal_ok')) throw new Error('answers leaked')
    }
    // in a ring of 3, Dani is next to both others: only the Olivia–Riya link is a yes–yes
    eq(seen.length, 1, 'one name shown')
    if (seen.includes('Dani')) throw new Error('Dani said no but sees a name')
  })
  await check('exchange day: the 5-minute timer reveals circles whose exchange has come', async () => {
    // Riya starts this one (Olivia has used up her 6 new circles an hour)
    const c = await (await post('/api/circles', riyaTok, { ...circle, name: 'Exchange day', gifts: 1 })).json()
    for (const [name, tok] of [['Olivia', orgTok], ['Dani', daniTok]]) {
      eq((await post(`/api/invite/${c.invite_code}/join`, tok, { display_name: name })).status, 200, 'join')
    }
    eq((await post(`/api/circles/${c.id}/draw`, riyaTok)).status, 200, 'draw')
    await psql([], `set session_replication_role = replica; update hearth.circles set draw_at = now() - interval '3 days', exchange_at = now() - interval '1 minute' where id = '${c.id}';`)
    eq((await fetch(`${API}/cdn-cgi/handler/scheduled?cron=*/5+*+*+*+*`)).status, 200, 'timer ran')
    for (let i = 0; i < 20; i++) {
      const e = await entryOf(orgTok, c.id)
      if (e.circle.status === 'revealed') { eq(e.santas.length, 1, 'santas'); return }
      await new Promise((ok) => setTimeout(ok, 250))
    }
    throw new Error('not revealed by the timer')
  })
  await check('the Mac gets the reveal with its sync', async () => {
    const c = await (await post('/api/connect/start', orgTok)).json()
    const t3 = (await (await dev('POST', '/api/connect/finish', null, { code: c.code })).json()).token
    const s = await (await dev('GET', '/api/device/sync', t3)).json()
    const e = s.missions.find((x) => x.circle.id === lit.id)
    eq([e.circle.status, e.santas.length, typeof e.santas[0].name], ['revealed', 1, 'string'], 'reveal on the Mac')
    eq((await dev('POST', '/api/device/disconnect', t3)).status, 200, 'disconnect')
  })
  // ───────── notes from your Santa, "I have their gift", muting ─────────
  let nc, riyaGiftee
  const tokOf = { Olivia: orgTok, Riya: riyaTok, Dani: daniTok }
  await check('a fresh drawn circle for notes (Dani organizes)', async () => {
    nc = await (await post('/api/circles', daniTok, { ...circle, name: 'Notes', gifts: 1 })).json()
    for (const [name, tok] of [['Dani', daniTok], ['Riya', riyaTok], ['Olivia', orgTok]]) {
      eq((await post(`/api/invite/${nc.invite_code}/join`, tok, { display_name: name })).status, 200, 'join')
    }
    eq((await post(`/api/circles/${nc.id}/draw`, daniTok)).status, 200, 'draw')
    riyaGiftee = (await entryOf(riyaTok, nc.id)).missions[0].giftee.name
  })
  await check('notes need sign-in, and only go to your own giftee', async () => {
    await expectErr(await post(`/api/missions/${nc.id}/note`, null, { loop: 1, body: 'hi' }), 401, 'signed_out')
    await expectErr(await post(`/api/missions/${nc.id}/note`, toks.Esha, { loop: 1, body: 'hi' }), 404, 'not_found')
  })
  await check('notes are checked: length, links, contact details, rude words, bad input', async () => {
    const send = (body) => post(`/api/missions/${nc.id}/note`, riyaTok, body)
    await expectErr(await send({ loop: 1 }), 400, 'note_required')
    await expectErr(await send({ loop: 1, body: '   ' }), 400, 'note_required')
    await expectErr(await send({ loop: 1, body: 'x'.repeat(151) }), 400, 'too_long')
    await expectErr(await send({ loop: 1, body: 'look at www.example.com/gift' }), 400, 'note_has_link')
    await expectErr(await send({ loop: 1, body: 'call me 98765 43210' }), 400, 'note_has_contact')
    await expectErr(await send({ loop: 1, body: 'you are a bitch' }), 400, 'please_rephrase')
    await expectErr(await send({ loop: 9, body: 'hi' }), 400, 'bad_loop')
  })
  await check('a note waits until the morning, then the giftee has it (never who wrote it)', async () => {
    const r = await post(`/api/missions/${nc.id}/note`, riyaTok, { loop: 1, body: '  Hope your week   is cozy ☕  ' })
    eq(r.status, 200, 'send'); const b = await r.json(); eq(b.body, 'Hope your week is cozy ☕', 'tidied')
    if (!(Date.parse(b.deliver_at) > Date.now())) throw new Error('arrives in the future')
    eq((await entryOf(riyaTok, nc.id)).missions[0].note_today.body, 'Hope your week is cozy ☕', 'waiting to go')
    eq((await entryOf(tokOf[riyaGiftee], nc.id)).notes.length, 0, 'not yet')
    await psql([], `update hearth.notes set deliver_at = now() - interval '1 minute' where circle_id = '${nc.id}';`)
    const e = await entryOf(tokOf[riyaGiftee], nc.id)
    eq([e.notes.length, e.notes[0].body, e.notes[0].loop], [1, 'Hope your week is cozy ☕', 1], 'arrived')
    if (JSON.stringify(e).includes('Riya')) throw new Error('the note gave Riya away')
  })
  await check('the giftee can turn notes off (the Santa is told) and back on', async () => {
    eq((await post(`/api/missions/${nc.id}/mute`, tokOf[riyaGiftee], { loop: 1, muted: true })).status, 200, 'mute')
    eq((await entryOf(tokOf[riyaGiftee], nc.id)).notes.length, 0, 'hidden')
    eq((await entryOf(riyaTok, nc.id)).missions[0].notes_off, true, 'Santa told')
    await psql([], `update hearth.notes set sent_on = sent_on - 1 where circle_id = '${nc.id}';`)
    await expectErr(await post(`/api/missions/${nc.id}/note`, riyaTok, { loop: 1, body: 'still there?' }), 400, 'notes_off')
    await expectErr(await post(`/api/missions/${nc.id}/mute`, tokOf[riyaGiftee], { loop: 1, muted: 'yes' }), 400, 'bad_muted')
    eq((await post(`/api/missions/${nc.id}/mute`, tokOf[riyaGiftee], { loop: 1, muted: false })).status, 200, 'unmute')
    eq((await entryOf(tokOf[riyaGiftee], nc.id)).notes.length, 1, 'back')
  })
  await check('"I have their gift": the organizer sees a count, never whose', async () => {
    eq((await post(`/api/missions/${nc.id}/ready`, riyaTok, { loop: 1, ready: true })).status, 200, 'ready')
    eq((await entryOf(riyaTok, nc.id)).missions[0].gift_ready, true, 'ticked')
    const v = await (await get(`/api/circles/${nc.id}`, daniTok)).json()
    eq([v.gifts_ready, v.gifts_total], [1, 3], 'count')
    if (JSON.stringify(v.people).includes('ready')) throw new Error('whose gift leaked')
    await expectErr(await post(`/api/missions/${nc.id}/ready`, riyaTok, { loop: 1 }), 400, 'bad_ready')
  })
  await check('a note can be reported by the person who got it (hidden at once)', async () => {
    const id = (await entryOf(tokOf[riyaGiftee], nc.id)).notes[0].id
    const other = Object.keys(tokOf).find((n) => n !== riyaGiftee)
    await expectErr(await post(`/api/notes/${id}/report`, tokOf[other]), 404, 'not_found')
    await expectErr(await post('/api/notes/not-a-note/report', riyaTok), 404, 'not_found')
    eq((await post(`/api/notes/${id}/report`, tokOf[riyaGiftee])).status, 200, 'report')
    eq((await entryOf(tokOf[riyaGiftee], nc.id)).notes.length, 0, 'hidden')
  })
  await check('from a Mac: write a note, tick the gift, turn notes off and on', async () => {
    const c = await (await post('/api/connect/start', daniTok)).json()
    const t4 = (await (await dev('POST', '/api/connect/finish', null, { code: c.code })).json()).token
    eq((await dev('POST', '/api/device/note', t4, { circle: nc.id, loop: 1, body: 'From my Mac' })).status, 200, 'note')
    await expectErr(await dev('POST', '/api/device/note', t4, { circle: nc.id, loop: 1, body: 'www.x.com/y' }), 400, 'note_has_link')
    eq((await dev('POST', '/api/device/ready', t4, { circle: nc.id, loop: 1, ready: true })).status, 200, 'ready')
    eq((await dev('POST', '/api/device/mute', t4, { circle: nc.id, loop: 1, muted: true })).status, 200, 'mute')
    eq((await dev('POST', '/api/device/mute', t4, { circle: nc.id, loop: 1, muted: false })).status, 200, 'unmute')
    await expectErr(await dev('POST', '/api/device/note', null, { circle: nc.id, loop: 1, body: 'hi' }), 401, 'device_unknown')
    const s = await (await dev('GET', '/api/device/sync', t4)).json()
    const m = s.missions.find((x) => x.circle.id === nc.id).missions[0]
    eq([m.note_today.body, m.gift_ready], ['From my Mac', true], 'synced back')
    eq((await dev('POST', '/api/device/disconnect', t4)).status, 200, 'disconnect')
  })
  // ───────── the Christmas note from Chaitanya ─────────
  const notesAt = (at, zone, circles = []) => withChristmasNote({ at, circles, missions: [] }, zone).missions.flatMap((m) => m.notes)
  await check('the Christmas note starts at 6 PM on the 24th, where the Mac is', () => {
    for (const [zone, six] of [['Asia/Kolkata', '2026-12-24T12:30'], ['America/New_York', '2026-12-24T23:00'], ['Pacific/Auckland', '2026-12-24T05:00'],
      ['America/Los_Angeles', '2026-12-25T02:00'], ['Pacific/Kiritimati', '2026-12-24T04:00'], ['Asia/Kathmandu', '2026-12-24T12:15'], ['UTC', '2026-12-24T18:00']]) {
      const start = new Date(`${six}:00Z`)
      eq(notesAt(new Date(+start - 1000).toISOString(), zone).length, 0, `${zone} a second before`)
      eq(notesAt(start.toISOString(), zone).map((n) => n.at), [`${six}:00+00:00`], `${zone} at six`)
      eq(notesAt('2027-01-14T12:00:00Z', zone).length, 1, `${zone} in January`)
    }
  })
  await check('no zone, or a nonsense one: the circle’s time, then India’s', () => {
    eq(notesAt('2026-12-24T22:59:00Z', undefined, [{ timezone: 'America/New_York' }]).length, 0, 'circle, before')
    eq(notesAt('2026-12-24T23:00:00Z', undefined, [{ timezone: 'America/New_York' }]).length, 1, 'circle, at six')
    for (const zone of [undefined, null, '', 'Mars/Olympus']) {
      eq(notesAt('2026-12-24T12:29:00Z', zone).length, 0, `${zone}, before`)
      eq(notesAt('2026-12-24T12:30:00Z', zone).length, 1, `${zone}, at six`)
    }
  })
  await check('the Mac’s sync carries the note once it’s time, and is otherwise unchanged', async () => {
    const c = await (await post('/api/connect/start', daniTok)).json()
    const t5 = (await (await dev('POST', '/api/connect/finish', null, { code: c.code })).json()).token
    const syncAt = async (at) => {           // the server's clock is the database's
      await psql([], `do $do$ begin execute regexp_replace(pg_get_functiondef('public.api_device_sync(text)'::regprocedure), '''at'', [^)]*[)]', '''at'', to_jsonb(''${at}''::text)'); end $do$;`)
      return (await dev('GET', '/api/device/sync', t5)).json()
    }
    const before = await syncAt('2026-12-24T03:00:00+00:00')        // not 6 PM anywhere yet
    const after = await syncAt('2026-12-25T06:30:00+00:00')         // past 6 PM everywhere
    eq([before.at, after.at], ['2026-12-24T03:00:00+00:00', '2026-12-25T06:30:00+00:00'], 'clock')
    eq(before.missions.some((m) => m.circle.id === 'christmas-2026'), false, 'before')
    eq([after.name, after.circles, after.missions.slice(0, -1)], [before.name, before.circles, before.missions], 'everything else')
    const mine = after.missions.at(-1)
    eq([mine.circle.id, mine.missions, mine.notes.length, mine.notes[0].body], ['christmas-2026', [], 1, CHRISTMAS_NOTE], 'the note')
    eq((await dev('POST', '/api/device/disconnect', t5)).status, 200, 'disconnect')
  })
  // ───────── the Big Fire ─────────
  const wisher = async (n) => {
    const sub = `00000000-0000-0000-0000-000000f1${String(n).padStart(4, '0')}`
    await psql([], `insert into auth.users values ('${sub}', 'wisher${n}@example.com') on conflict do nothing;`)
    const t = await token({ email: `wisher${n}@example.com`, user_metadata: { full_name: `Wisher ${n}` } }, { sub })
    await get('/api/me', t)
    return t
  }
  const macKey = () => Buffer.from(crypto.getRandomValues(new Uint8Array(32))).toString('base64url')
  const W = { name: 'Meera', country: 'IN', city: 'Pune', wish: 'one slow Sunday with my sister', note: 'Stay warm.', born: 1998, consent: true }
  const gifts = async (key, have = [], auth = null) => {
    const r = await fetch(`${API}/api/fire/gifts`, { method: 'POST', headers: { 'content-type': 'application/json', ...(auth ? { authorization: `Device ${auth}` } : {}) }, body: JSON.stringify({ key, have }) })
    eq(r.status, 200, 'gifts'); return r.json()
  }
  const w1 = await wisher(1), w2 = await wisher(2), w3 = await wisher(3), w4 = await wisher(4)

  await check('leaving a wish needs sign-in, an age, a place and a yes', async () => {
    await expectErr(await post('/api/fire', null, W), 401, 'signed_out')
    await expectErr(await get('/api/fire'), 401, 'signed_out')
    await expectErr(await post('/api/fire', w1, { ...W, born: 2011 }), 400, 'fire_too_young')
    for (const born of [undefined, '1998', 1.5, 1200]) await expectErr(await post('/api/fire', w1, { ...W, born }), 400, 'fire_born_required')
    await expectErr(await post('/api/fire', w1, { ...W, consent: 'yes' }), 400, 'fire_consent_required')
    for (const p of [{ country: 'XX' }, { country: undefined }, { city: 'Smallville' }, { country: 'US' }, { city: 5 }]) await expectErr(await post('/api/fire', w1, { ...W, ...p }), 400, 'fire_place_required')
    await expectErr(await post('/api/fire', w1, { ...W, name: ' ' }), 400, 'fire_name_required')
    await expectErr(await post('/api/fire', w1, { ...W, wish: '\u200b \u202e' }), 400, 'fire_wish_required')
    eq((await expectErr(await post('/api/fire', w1, { ...W, wish: 'x'.repeat(141) }), 400, 'too_long')).max, 140, 'max')
    eq((await expectErr(await post('/api/fire', w1, { ...W, note: 'x'.repeat(101) }), 400, 'too_long')).field, 'note', 'field')
    eq((await (await get('/api/fire', w1)).json()).wish, null, 'nothing kept')
  })
  await check('nothing that leads one stranger to another gets through', async () => {
    const bad = {
      fire_has_link: ['see https://x.y', 'www.me', 'mysite.com please', 'mysite dot com', 'mysite (dot) in', 'ｍｙｓｉｔｅ.ｃｏｍ', 'hi//there', 'my\u200bsite.com'],
      fire_has_contact: ['write to @meera', 'me@home', 'ig: meera', 'insta - x, insta: meera', 'follow me', 'DM me!', 'add me', 'find me on telegram', 'my insta is meera', '98765 43210', '+91 (987) 654-321', '९८७६५४३२१०', '98\u200d76543210'],
      please_rephrase: ['f u c k it', 'a sh1t year', 'x\u0335\u0336\u0337\u0338\u0335\u0336'],
    }
    for (const [code, list] of Object.entries(bad)) for (const text of list) {
      const a = await post('/api/fire', w1, { ...W, wish: text }); const b = await a.json()
      eq([text, a.status, b.error, b.field], [text, 400, code, 'wish'], 'wish')
      const c = await post('/api/fire', w1, { ...W, note: text }); eq([text, (await c.json()).error], [text, code], 'note')
    }
    for (const name of ['Meera99', '@meera', 'M', 'x.com/me', '😀', '-Meera', 'fuck']) {
      const r = await post('/api/fire', w4, { ...W, name }); if (name === 'M') { eq(r.status, 200, name); continue }
      eq([name, r.status], [name, 400], 'name')
    }
    eq((await send('DELETE', '/api/fire', w4)).status, 200, 'tidy up')
  })
  await check('ordinary wishes do', async () => {
    const good = ['I want to rest. In 2027, more of that.', 'a home. Me and my dog.', 'for Mum to add me to the family recipe book', 'snow in Scunthorpe ❄️ 👨‍👩‍👧', 'मेरी दादी की सेहत', 'to run 10 km by 2027', 'my insta to feel less important']
    const r = []
    for (const wish of good) r.push([wish, (await (await post('/api/fire', w4, { ...W, name: 'Zoë-Ann O’Neil', wish })).json()).wish?.wish])
    eq(r, good.map((g) => [g, g]), 'kept as written')
    eq((await send('DELETE', '/api/fire', w4)).status, 200, 'tidy up')
  })
  let mine
  await check('a safe wish goes out at once, and only the city shows', async () => {
    const r = await post('/api/fire', w1, W); eq(r.status, 200, 'status')
    mine = (await r.json()).wish
    eq([mine.name, mine.place, mine.wish, mine.note, mine.status, mine.reached], ['Meera', 'Pune', W.wish, 'Stay warm.', 'ok', 0], 'wish')
    const c = (await (await post('/api/fire', w2, { ...W, name: 'Tom', country: 'IE', city: '', wish: 'a good book', note: '' })).json()).wish
    eq([c.place, c.note, c.status], ['Ireland', null, 'ok'], 'country')
    const kept = await psql([], `select w::text from hearth.bigfire_wishes w;`)
    if (/1998/.test(kept.out)) throw new Error('the birth year was kept')
  })
  await check('the AI says no: held, with a reason, and nobody gets it', async () => {
    const no = (await (await post('/api/fire', w3, { ...W, wish: 'zzunsafe thing' })).json()).wish
    eq([no.status, no.held_why, no.held_code], ['held', 'check', 'S1'], 'held')
    const sad = (await (await post('/api/fire', w3, { ...W, wish: 'zzhurt thing' })).json()).wish
    eq(sad.held_code, 'S11', 'hurt')
  })
  const M1 = macKey(), M2 = macKey()
  await check('no answer from the AI, or an odd one: the wish waits, and the 5-minute job asks again', async () => {
    for (const w of ['zzodd thing', 'zzdown thing']) eq((await (await post('/api/fire', w3, { ...W, wish: w })).json()).wish.status, 'pending', w)
    const all = (await gifts(M1)).wishes.map((w) => w.wish).sort()
    eq(all, ['a good book', W.wish].sort(), 'only the two that passed')
    const job = async () => { await psql([], `update hearth.bigfire_wishes set tried_at = now() - interval '10 minutes';`); eq((await fetch(`${API}/cdn-cgi/handler/scheduled`)).status, 200, 'job'); await new Promise((r) => setTimeout(r, 1500)) }
    await job(); eq((await (await get('/api/fire', w3)).json()).wish.status, 'pending', 'still down')
    await psql([], `update hearth.bigfire_wishes set wish = 'a tidy desk' where status = 'pending';`)
    await job(); eq((await (await get('/api/fire', w3)).json()).wish.status, 'ok', 'back up')
  })
  await check('a Mac gets five plain things per wish, two wishes a day, and keeps count', async () => {
    eq((await gifts(M1)).wishes, [], 'no third today')
    const got = (await gifts(M2)).wishes
    eq([got.length, Object.keys(got[0]).sort()], [2, ['id', 'name', 'note', 'place', 'wish']], 'shape')
    eq(got.some((w) => w.wish === 'a tidy desk'), true, 'least travelled first')
    eq((await (await get('/api/fire', w1)).json()).wish.reached >= 1, true, 'reached')
    for (const key of [undefined, 'short', 'x'.repeat(44), 5]) await expectErr(await post('/api/fire/gifts', null, { key }), 400, 'bad_key')
  })
  await check('a connected Mac never brings its owner their own wish', async () => {
    const c = await (await post('/api/connect/start', w1)).json()
    const t = (await (await dev('POST', '/api/connect/finish', null, { code: c.code })).json()).token
    const got = (await gifts(macKey(), [], t)).wishes
    eq([got.length, got.some((w) => w.id === mine.id)], [2, false], 'somebody else’s')
    eq((await gifts(macKey(), [], 'nonsense')).wishes.length, 2, 'a bad key is just a Mac')
  })
  await check('changed, deleted or reported: it leaves every Mac', async () => {
    eq((await gifts(M1, [mine.id, 'not-an-id', 7])).gone, [], 'still there')
    const newer = (await (await post('/api/fire', w1, { ...W, wish: 'two slow Sundays' })).json()).wish
    eq((await gifts(M1, [mine.id])).gone, [mine.id], 'changed')
    await expectErr(await post('/api/fire/report', null, { key: M1, wish: newer.id }), 404, 'not_found')          // M1 never had it
    await psql([], `update hearth.fire_macs set day = day - 1;`)
    eq((await gifts(M1)).wishes.some((w) => w.id === newer.id), true, 'the new one comes')
    eq((await post('/api/fire/report', null, { key: M1, wish: newer.id })).status, 200, 'report')
    eq((await gifts(M2, [newer.id])).gone, [newer.id], 'reported')
    const v = await (await get('/api/fire', w1)).json()
    eq([v.held, v.wish.status, v.wish.held_why], [true, 'held', 'report'], 'its writer is told')
    await expectErr(await post('/api/fire', w1, { ...W, wish: 'something else' }), 400, 'fire_held')
    const tom = (await (await get('/api/fire', w2)).json()).wish.id
    eq((await (await send('DELETE', '/api/fire', w2)).json()).wish, null, 'taken back')
    eq((await gifts(M2, [tom])).gone, [tom], 'deleted')
    await expectErr(await post('/api/fire/report', null, { key: M1, wish: 'nope' }), 404, 'not_found')
  })
  await check('the pause switch stops it all', async () => {
    await psql([], `update hearth.flags set enabled = true where key = 'bigfire_paused';`)
    await expectErr(await post('/api/fire', w2, W), 400, 'fire_paused')
    eq((await gifts(macKey())).wishes, [], 'no wishes')
    await psql([], `update hearth.flags set enabled = false where key = 'bigfire_paused';`)
  })
  await check('when the season ends, the 5-minute job deletes every wish', async () => {
    await psql([], `update hearth.flags set value = '"2020-01-01T00:00:00Z"' where key = 'season_ends';`)
    await expectErr(await post('/api/fire', w2, W), 400, 'fire_closed')
    eq((await fetch(`${API}/cdn-cgi/handler/scheduled`)).status, 200, 'job'); await new Promise((r) => setTimeout(r, 1200))
    eq((await psql([], `select (select count(*) from hearth.bigfire_wishes) + (select count(*) from hearth.fire_macs);`)).out.trim(), '0', 'left')
    await psql([], `update hearth.flags set value = '"2027-01-15T00:00:00Z"' where key = 'season_ends';`)
  })
} finally {
  worker.kill('SIGTERM')
  fake.close()
}
console.log(`\n${passed} passed${process.exitCode ? ', some FAILED' : ''}`)
if (process.exitCode) console.log(log.split('\n').slice(-30).join('\n'))
process.exit(process.exitCode ?? 0)

// The Big Fire: leave one wish on the website, and it turns up under a stranger's tree. A stranger only ever sees a first
// name, a place, the wish and a short note. Every wish passes the word rules here, then the AI check (guard.ts), before
// anyone else can see it. The database (0010_big_fire.sql) keeps the limits: one wish each, 2 a day per Mac.
import { verifyUser } from './auth'
import { checkStranger, checkStrangerName, tidy } from './checks'
import { rpc } from './db'
import { deviceHash, sha256hex, TOKEN, visitor } from './devices'
import type { Config } from './env'
import { guard, type Wish } from './guard'
import { HttpError, json, readJson } from './http'
import { placeShown } from '../src/lib/places'

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
/** 16 by the end of the season's year. The birth year is only used for this; Hearth doesn't keep it. */
const BORN_BY = 2010

interface Mine { wish: (Wish & { status: string }) | null }

// ───────── the website ─────────

export async function fireMe(req: Request, cfg: Config) {
  const user = await verifyUser(req, cfg)
  return json(await rpc(cfg, 'api_fire_me', { p_uid: user.id }))
}

export async function fireSave(req: Request, cfg: Config) {
  const user = await verifyUser(req, cfg)
  const b = await readJson(req)
  const text = (k: string, max: number, missing: string | null) => {
    const t = typeof b[k] === 'string' ? tidy(b[k]) : ''
    if (!t && missing) throw new HttpError(400, missing, { field: k })
    if ([...t].length > max) throw new HttpError(400, 'too_long', { max, field: k })
    return t
  }
  const name = text('name', 20, 'fire_name_required')
  const place = placeShown(b.country, b.city)
  if (!place) throw new HttpError(400, 'fire_place_required', { field: 'place' })
  const wish = text('wish', 140, 'fire_wish_required')
  const note = text('note', 100, null) || null
  if (typeof b.born !== 'number' || !Number.isInteger(b.born) || b.born < 1900) throw new HttpError(400, 'fire_born_required', { field: 'born' })
  if (b.born > BORN_BY) throw new HttpError(400, 'fire_too_young', { field: 'born' })
  if (b.consent !== true) throw new HttpError(400, 'fire_consent_required', { field: 'consent' })
  checkStrangerName(name)
  checkStranger(wish, 'wish')
  if (note) checkStranger(note, 'note')

  const mine = await rpc<Mine>(cfg, 'api_fire_save', {
    p_uid: user.id, p_name: name, p_place: place, p_wish: wish, p_note: note, p_old_enough: true,
  })
  if (mine.wish?.status !== 'pending' || !(await check(cfg, mine.wish))) return json(mine)
  return json(await rpc(cfg, 'api_fire_me', { p_uid: user.id }))
}

export async function fireDelete(req: Request, cfg: Config) {
  const user = await verifyUser(req, cfg)
  return json(await rpc(cfg, 'api_fire_delete', { p_uid: user.id }))
}

// ───────── the AI check ─────────

/** Ask about one wish and write down the answer. False: no answer yet, so it keeps waiting. */
async function check(cfg: Config, w: Wish): Promise<boolean> {
  const v = await guard(cfg, w)
  if (!v) return false
  await rpc(cfg, 'api_fire_checked', { p_wish: w.id, p_ok: v.ok, p_code: v.ok ? null : v.code })
  return true
}

/** Every 5 minutes: wishes the AI hasn't answered yet, and (once the season is over) deleting everything. */
export async function fireDue(cfg: Config) {
  const due = await rpc<{ waiting: Wish[]; deleted: number }>(cfg, 'api_fire_due')
  if (due.deleted) console.log('the season is over: deleted every Big Fire wish', due.deleted)
  let checked = 0
  for (const w of due.waiting) {
    if (!(await check(cfg, w))) break       // out of today's allowance, or the AI is down: the rest would fail too
    checked++
  }
  if (due.waiting.length) console.log('big fire', { waiting: due.waiting.length, checked })
}

// ───────── the Mac ─────────

/** The key each Mac makes up for itself. It isn't an account: it only stops the same wish coming twice. */
async function macKey(b: Record<string, unknown>): Promise<string> {
  if (typeof b.key !== 'string' || !TOKEN.test(b.key)) throw new HttpError(400, 'bad_key')
  return sha256hex(b.key)
}

export async function fireGifts(req: Request, cfg: Config) {
  const b = await readJson(req)
  const key = await macKey(b)
  const have = Array.isArray(b.have) ? b.have.filter((x): x is string => typeof x === 'string' && UUID.test(x)).slice(0, 60) : []
  // A connected Mac says whose it is, only so that it never brings you your own wish.
  const owner = req.headers.has('authorization') ? await deviceHash(req).catch(() => null) : null
  return json(await rpc(cfg, 'api_fire_gifts', { p_key_hash: key, p_have: have, p_token_hash: owner, p_who: await visitor(req, cfg) }))
}

export async function fireReport(req: Request, cfg: Config) {
  const b = await readJson(req)
  const key = await macKey(b)
  if (typeof b.wish !== 'string' || !UUID.test(b.wish)) throw new HttpError(404, 'not_found')
  return json(await rpc(cfg, 'api_fire_report', { p_key_hash: key, p_wish: b.wish }))
}

// Circles: start one, preview an invite, join (or edit your answers), and the organizer's tools.
// The database checks every rule again; these checks are here so people get a clear reason early.
import { verifyUser } from './auth'
import { checkShort, checkWish, cleanInstagram, cleanLinkedin, cleanWishlist, cleanX } from './checks'
import { rpc } from './db'
import type { Config } from './env'
import { HttpError, json, readJson } from './http'

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
const CODE = /^[a-z]{3,10}-[a-z]{3,10}-[0-9]{4}$/i

export function circleId(raw: string): string {
  if (!UUID.test(raw)) throw new HttpError(404, 'not_found')
  return raw.toLowerCase()
}

export function inviteCode(raw: string): string {
  if (!CODE.test(raw)) throw new HttpError(404, 'invite_not_found')
  return raw.toLowerCase()
}

// ───────── reading the body ─────────
type Body = Record<string, unknown>

function str(b: Body, k: string, required = false): string | null {
  const v = b[k]
  if (v === undefined || v === null || (typeof v === 'string' && v.trim() === '')) {
    if (required) throw new HttpError(400, `${k}_required`)
    return null
  }
  if (typeof v !== 'string') throw new HttpError(400, `bad_${k}`)
  return v
}

function int(b: Body, k: string, required = false): number | null {
  const v = b[k]
  if (v === undefined || v === null || v === '') {
    if (required) throw new HttpError(400, `${k}_required`)
    return null
  }
  if (typeof v !== 'number' || !Number.isInteger(v)) throw new HttpError(400, `bad_${k}`)
  return v
}

function when(b: Body, k: string, required = false): string | null {
  const s = str(b, k, required)
  if (s === null) return null
  const t = Date.parse(s)
  // ISO 8601 with a zone, e.g. 2026-12-24T19:00:00+05:30 or …Z. No bare dates: the zone matters.
  if (!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:\d{2})$/.test(s) || Number.isNaN(t)) {
    throw new HttpError(400, `bad_${k}`)
  }
  return new Date(t).toISOString()
}

function chips(b: Body, k: string): string[] {
  const v = b[k]
  if (v === undefined || v === null) return []
  if (!Array.isArray(v) || v.some((x) => typeof x !== 'string')) throw new HttpError(400, `bad_${k}`)
  const out = [...new Set((v as string[]).map((x) => x.trim().replace(/\s+/g, ' ')).filter(Boolean))]
  if (out.length > 3) throw new HttpError(400, 'too_many_chips')
  for (const c of out) {
    if (c.length > 24) throw new HttpError(400, 'too_long', { max: 24, field: k })
    checkShort(c, k)
  }
  return out
}

function settings(b: Body) {
  const name = str(b, 'name', true)
  checkShort(name, 'name')
  const amount = int(b, 'budget_amount')
  const currency = str(b, 'budget_currency')
  if ((amount === null) !== (currency === null)) throw new HttpError(400, 'bad_budget')
  if (currency !== null && !/^[A-Za-z]{3}$/.test(currency)) throw new HttpError(400, 'bad_budget')
  const reveal = str(b, 'reveal') ?? 'everyone'
  if (reveal !== 'everyone' && reveal !== 'both_agree') throw new HttpError(400, 'bad_reveal')
  const timezone = str(b, 'timezone', true)!
  if (timezone.length > 64) throw new HttpError(400, 'bad_timezone')
  return {
    p_name: name,
    p_gifts: int(b, 'gifts') ?? 1,
    p_exchange_at: when(b, 'exchange_at', true),
    p_timezone: timezone,
    p_draw_at: when(b, 'draw_at'),
    p_budget_amount: amount,
    p_budget_currency: currency?.toUpperCase() ?? null,
    p_reveal: reveal,
  }
}

/** A short hash of the visitor's address for rate limits. The address itself is never stored. */
async function visitor(req: Request, cfg: Config): Promise<string | null> {
  const ip = req.headers.get('cf-connecting-ip')
  if (!ip) return null
  const bytes = new TextEncoder().encode(`${cfg.secretKey.slice(-12)}:${ip}`)
  const hash = new Uint8Array(await crypto.subtle.digest('SHA-256', bytes))
  return [...hash.slice(0, 8)].map((x) => x.toString(16).padStart(2, '0')).join('')
}

// ───────── handlers ─────────

export async function createCircle(req: Request, cfg: Config) {
  const user = await verifyUser(req, cfg)
  const body = await readJson(req)
  return json(await rpc(cfg, 'api_create_circle', { p_uid: user.id, ...settings(body) }), 201)
}

/** Public: anyone with the link sees the circle's name, organizer, date and budget before signing in. */
export async function previewInvite(req: Request, cfg: Config, code: string) {
  return json(await rpc(cfg, 'api_circle_preview', { p_code: inviteCode(code), p_who: await visitor(req, cfg) }))
}

/** Join, or (if already in) save new answers. */
export async function joinCircle(req: Request, cfg: Config, code: string) {
  const user = await verifyUser(req, cfg)
  const b = await readJson(req)
  const name = str(b, 'display_name', true)
  checkShort(name, 'display_name')
  const wish = str(b, 'wish')
  checkWish(wish)
  const reveal = b.reveal_ok
  if (reveal !== undefined && reveal !== null && typeof reveal !== 'boolean') throw new HttpError(400, 'bad_reveal_ok')
  return json(await rpc(cfg, 'api_join_circle', {
    p_uid: user.id,
    p_code: inviteCode(code),
    p_display_name: name,
    p_wish: wish,
    p_likes: chips(b, 'likes'),
    p_dislikes: chips(b, 'dislikes'),
    p_wishlist: cleanWishlist(b.wishlist),
    p_linkedin: cleanLinkedin(b.linkedin),
    p_x: cleanX(b.x),
    p_instagram: cleanInstagram(b.instagram),
    p_reveal_ok: reveal ?? null,
    // Passed the word list and rules. (The AI check joins later for the Big Fire, where strangers read wishes.)
    p_wish_status: 'ok',
  }))
}

export async function myCircle(req: Request, cfg: Config, id: string) {
  const user = await verifyUser(req, cfg)
  return json(await rpc(cfg, 'api_my_circle', { p_uid: user.id, p_circle: circleId(id) }))
}

export async function updateCircle(req: Request, cfg: Config, id: string) {
  const user = await verifyUser(req, cfg)
  const body = await readJson(req)
  return json(await rpc(cfg, 'api_update_circle', { p_uid: user.id, p_circle: circleId(id), ...settings(body) }))
}

export async function leaveCircle(req: Request, cfg: Config, id: string) {
  const user = await verifyUser(req, cfg)
  return json(await rpc(cfg, 'api_leave_circle', { p_uid: user.id, p_circle: circleId(id) }))
}

export async function newInvite(req: Request, cfg: Config, id: string) {
  const user = await verifyUser(req, cfg)
  return json(await rpc(cfg, 'api_new_invite', { p_uid: user.id, p_circle: circleId(id) }))
}

export async function removeMember(req: Request, cfg: Config, id: string) {
  const user = await verifyUser(req, cfg)
  const b = await readJson(req)
  const member = str(b, 'member', true)!
  if (!UUID.test(member)) throw new HttpError(400, 'bad_member')
  return json(await rpc(cfg, 'api_remove_member', { p_uid: user.id, p_circle: circleId(id), p_member: member.toLowerCase() }))
}

export async function deleteCircle(req: Request, cfg: Config, id: string) {
  const user = await verifyUser(req, cfg)
  return json(await rpc(cfg, 'api_delete_circle', { p_uid: user.id, p_circle: circleId(id) }))
}

// ───────── the draw and missions ─────────

/** The organizer lights the fire early, or (while nobody has opened their mission) draws again. */
export async function drawNow(req: Request, cfg: Config, id: string) {
  const user = await verifyUser(req, cfg)
  const b = await readJson(req)
  if (b.redraw !== undefined && typeof b.redraw !== 'boolean') throw new HttpError(400, 'bad_redraw')
  return json(await rpc(cfg, 'api_draw_now', { p_uid: user.id, p_circle: circleId(id), p_redraw: b.redraw === true }))
}

/** Organizer only: reveal the Santas now (gifts swapped before the planned time). */
export async function revealNow(req: Request, cfg: Config, id: string) {
  const user = await verifyUser(req, cfg)
  return json(await rpc(cfg, 'api_reveal_now', { p_uid: user.id, p_circle: circleId(id) }))
}

/** Your giftee(s) in every circle that has drawn names, and once revealed, who your own Santa was. Only ever yours. */
export async function myMissions(req: Request, cfg: Config) {
  const user = await verifyUser(req, cfg)
  return json(await rpc(cfg, 'api_my_missions', { p_uid: user.id }))
}

export async function openMission(req: Request, cfg: Config, id: string) {
  const user = await verifyUser(req, cfg)
  const b = await readJson(req)
  const loop = b.loop ?? 1
  if (typeof loop !== 'number' || !Number.isInteger(loop) || loop < 1 || loop > 3) throw new HttpError(400, 'bad_loop')
  return json(await rpc(cfg, 'api_open_mission', { p_uid: user.id, p_circle: circleId(id), p_loop: loop }))
}

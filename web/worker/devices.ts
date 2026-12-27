// Connect my Mac. The website asks for a one-time code (10 minutes); Hearth on the Mac trades it for a device key
// that lives in the Mac's Keychain. Only SHA-256 hashes of codes and keys reach the database.
import { verifyUser } from './auth'
import { withChristmasNote } from './christmas'
import { circleId } from './circles'
import { rpc } from './db'
import type { Config } from './env'
import { HttpError, json, readJson } from './http'

const ALPHABET = '0123456789ABCDEFGHJKMNPQRSTVWXYZ'          // Crockford base32: no I, L, O, U
const CODE = /^[0-9A-HJKMNP-TV-Z]{8}$/
export const TOKEN = /^[A-Za-z0-9_-]{43}$/

export async function sha256hex(s: string): Promise<string> {
  const d = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s)))
  return [...d].map((b) => b.toString(16).padStart(2, '0')).join('')
}
function randomCode(): string {
  const b = crypto.getRandomValues(new Uint8Array(8))
  return [...b].map((x) => ALPHABET[x % 32]).join('')
}
function randomToken(): string {
  const b = crypto.getRandomValues(new Uint8Array(32))
  return btoa(String.fromCharCode(...b)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
}
/** People type codes by hand: ignore case, spaces and dashes, and read O as 0, I and L as 1. */
export function normalizeCode(raw: unknown): string | null {
  if (typeof raw !== 'string') return null
  const c = raw.toUpperCase().replace(/[\s-]/g, '').replace(/O/g, '0').replace(/[IL]/g, '1')
  return CODE.test(c) ? c : null
}
/** Who's asking, for rate limits: a hash of the address, never the address. */
export async function visitor(req: Request, cfg: Config): Promise<string | null> {
  const ip = req.headers.get('cf-connecting-ip')
  return ip ? (await sha256hex(`${cfg.secretKey.slice(-12)}:${ip}`)).slice(0, 16) : null
}
/** `Authorization: Device <key>` → the key's hash. */
export async function deviceHash(req: Request): Promise<string> {
  const m = /^Device\s+(\S+)$/.exec(req.headers.get('authorization') ?? '')
  if (!m?.[1] || !TOKEN.test(m[1])) throw new HttpError(401, 'device_unknown')
  return sha256hex(m[1])
}

// ───────── the website ─────────

export async function connectStart(req: Request, cfg: Config) {
  const user = await verifyUser(req, cfg)
  const code = randomCode()
  const r = await rpc<{ expires_at: string }>(cfg, 'api_connect_start', { p_uid: user.id, p_code_hash: await sha256hex(code) })
  return json({ code: `${code.slice(0, 4)}-${code.slice(4)}`, link: `hearth://connect?code=${code}`, expires_at: r.expires_at })
}

export async function myDevices(req: Request, cfg: Config) {
  const user = await verifyUser(req, cfg)
  return json(await rpc(cfg, 'api_devices', { p_uid: user.id }))
}

export async function revokeDevice(req: Request, cfg: Config, id: string) {
  const user = await verifyUser(req, cfg)
  return json(await rpc(cfg, 'api_device_revoke', { p_uid: user.id, p_device: circleId(id) }))
}

// ───────── the Mac ─────────

export async function connectFinish(req: Request, cfg: Config) {
  const b = await readJson(req)
  const code = normalizeCode(b.code)
  if (!code) throw new HttpError(400, 'code_invalid')
  const label = typeof b.label === 'string' ? b.label.slice(0, 60) : null
  const token = randomToken()
  const r = await rpc<{ device: string; name: string | null }>(cfg, 'api_connect_finish', {
    p_code_hash: await sha256hex(code), p_token_hash: await sha256hex(token), p_label: label, p_who: await visitor(req, cfg),
  })
  return json({ token, name: r.name })
}

export async function deviceSync(req: Request, cfg: Config) {
  const sync = await rpc<Parameters<typeof withChristmasNote>[0]>(cfg, 'api_device_sync', { p_token_hash: await deviceHash(req) })
  return json(withChristmasNote(sync, req.cf?.timezone as string | undefined))
}

export async function deviceOpen(req: Request, cfg: Config) {
  const hash = await deviceHash(req)
  const b = await readJson(req)
  const loop = b.loop ?? 1
  if (typeof loop !== 'number' || !Number.isInteger(loop) || loop < 1 || loop > 3) throw new HttpError(400, 'bad_loop')
  if (typeof b.circle !== 'string') throw new HttpError(400, 'bad_circle')
  return json(await rpc(cfg, 'api_device_open', { p_token_hash: hash, p_circle: circleId(b.circle), p_loop: loop }))
}

export async function deviceDisconnect(req: Request, cfg: Config) {
  return json(await rpc(cfg, 'api_device_disconnect', { p_token_hash: await deviceHash(req) }))
}

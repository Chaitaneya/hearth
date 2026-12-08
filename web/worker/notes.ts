// Notes from your Secret Santa, "I have their gift", and turning notes off. From the website (signed in) or from a
// connected Mac (device key). Each person only ever touches their own missions; the database checks that too.
import { verifyUser } from './auth'
import { checkNote } from './checks'
import { circleId } from './circles'
import { rpc } from './db'
import { deviceHash } from './devices'
import type { Config } from './env'
import { HttpError, json, readJson } from './http'

type Body = Record<string, unknown>
export const NOTE_MAX = 150

function loopOf(b: Body): number {
  const loop = b.loop ?? 1
  if (typeof loop !== 'number' || !Number.isInteger(loop) || loop < 1 || loop > 3) throw new HttpError(400, 'bad_loop')
  return loop
}
function flag(b: Body, k: string): boolean {
  if (typeof b[k] !== 'boolean') throw new HttpError(400, `bad_${k}`)
  return b[k] as boolean
}
/** The note itself: 1–150 characters (after tidying spaces), no links, no contact details, nothing rude. */
function noteText(b: Body): string {
  if (typeof b.body !== 'string') throw new HttpError(400, 'note_required')
  const text = b.body.replace(/\s+/g, ' ').trim()
  if (!text) throw new HttpError(400, 'note_required')
  if ([...text].length > NOTE_MAX) throw new HttpError(400, 'too_long', { max: NOTE_MAX })
  checkNote(text)
  return text
}
function deviceCircle(b: Body): string {
  if (typeof b.circle !== 'string') throw new HttpError(400, 'bad_circle')
  return circleId(b.circle)
}

// ───────── website ─────────

export async function sendNote(req: Request, cfg: Config, id: string) {
  const user = await verifyUser(req, cfg)
  const b = await readJson(req)
  const loop = loopOf(b), body = noteText(b)
  return json(await rpc(cfg, 'api_send_note', { p_uid: user.id, p_circle: circleId(id), p_loop: loop, p_body: body, p_status: 'ok' }))
}

export async function giftReady(req: Request, cfg: Config, id: string) {
  const user = await verifyUser(req, cfg)
  const b = await readJson(req)
  return json(await rpc(cfg, 'api_gift_ready', { p_uid: user.id, p_circle: circleId(id), p_loop: loopOf(b), p_ready: flag(b, 'ready') }))
}

export async function muteNotes(req: Request, cfg: Config, id: string) {
  const user = await verifyUser(req, cfg)
  const b = await readJson(req)
  return json(await rpc(cfg, 'api_mute_notes', { p_uid: user.id, p_circle: circleId(id), p_loop: loopOf(b), p_muted: flag(b, 'muted') }))
}

export async function reportNote(req: Request, cfg: Config, id: string) {
  const user = await verifyUser(req, cfg)
  return json(await rpc(cfg, 'api_report_note', { p_uid: user.id, p_note: circleId(id) }))
}

// ───────── a connected Mac ─────────

export async function deviceNote(req: Request, cfg: Config) {
  const hash = await deviceHash(req)
  const b = await readJson(req)
  const circle = deviceCircle(b), loop = loopOf(b), body = noteText(b)
  return json(await rpc(cfg, 'api_device_note', { p_token_hash: hash, p_circle: circle, p_loop: loop, p_body: body, p_status: 'ok' }))
}

export async function deviceReady(req: Request, cfg: Config) {
  const hash = await deviceHash(req)
  const b = await readJson(req)
  return json(await rpc(cfg, 'api_device_ready', { p_token_hash: hash, p_circle: deviceCircle(b), p_loop: loopOf(b), p_ready: flag(b, 'ready') }))
}

export async function deviceMute(req: Request, cfg: Config) {
  const hash = await deviceHash(req)
  const b = await readJson(req)
  return json(await rpc(cfg, 'api_device_mute', { p_token_hash: hash, p_circle: deviceCircle(b), p_loop: loopOf(b), p_muted: flag(b, 'muted') }))
}

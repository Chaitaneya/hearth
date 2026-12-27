import { verifyUser } from './auth'
import {
  createCircle, deleteCircle, drawNow, joinCircle, leaveCircle, myCircle, myMissions, newInvite, openMission, previewInvite,
  removeMember, revealNow, updateCircle,
} from './circles'
import { rpc } from './db'
import { connectFinish, connectStart, deviceDisconnect, deviceOpen, deviceSync, myDevices, revokeDevice } from './devices'
import { config, type Config, type Env } from './env'
import { deviceMute, deviceNote, deviceReady, giftReady, muteNotes, reportNote, sendNote } from './notes'
import { fireDelete, fireDue, fireGifts, fireMe, fireReport, fireSave } from './fire'
import { fail, HttpError, json, readJson } from './http'

type Handler = (req: Request, cfg: Config, ...params: string[]) => Promise<Response>

// `:x` matches one path segment and is passed to the handler in order.
const routes: [method: string, path: string, handler: Handler][] = [
  ['GET', '/api/health', health],
  ['GET', '/api/me', me],
  ['POST', '/api/me/name', setName],
  ['POST', '/api/circles', createCircle],
  ['GET', '/api/circles/:id', myCircle],
  ['POST', '/api/circles/:id/settings', updateCircle],
  ['POST', '/api/circles/:id/leave', leaveCircle],
  ['POST', '/api/circles/:id/new-invite', newInvite],
  ['POST', '/api/circles/:id/remove', removeMember],
  ['DELETE', '/api/circles/:id', deleteCircle],
  ['POST', '/api/circles/:id/draw', drawNow],
  ['POST', '/api/circles/:id/reveal', revealNow],
  ['GET', '/api/invite/:code', previewInvite],
  ['POST', '/api/invite/:code/join', joinCircle],
  ['GET', '/api/missions', myMissions],
  ['POST', '/api/connect/start', connectStart],
  ['POST', '/api/connect/finish', connectFinish],
  ['GET', '/api/devices', myDevices],
  ['POST', '/api/devices/:id/revoke', revokeDevice],
  ['GET', '/api/device/sync', deviceSync],
  ['POST', '/api/device/open', deviceOpen],
  ['POST', '/api/device/disconnect', deviceDisconnect],
  ['POST', '/api/missions/:id/open', openMission],
  ['POST', '/api/missions/:id/note', sendNote],
  ['POST', '/api/missions/:id/ready', giftReady],
  ['POST', '/api/missions/:id/mute', muteNotes],
  ['POST', '/api/notes/:id/report', reportNote],
  ['POST', '/api/device/note', deviceNote],
  ['POST', '/api/device/ready', deviceReady],
  ['POST', '/api/device/mute', deviceMute],
  ['GET', '/api/fire', fireMe],
  ['POST', '/api/fire', fireSave],
  ['DELETE', '/api/fire', fireDelete],
  ['POST', '/api/fire/gifts', fireGifts],
  ['POST', '/api/fire/report', fireReport],
]
const table = routes.map(([method, path, handler]) => ({
  method,
  handler,
  re: new RegExp(`^${path.replace(/:[a-z]+/g, '([^/]+)')}$`),
}))

function route(method: string, path: string): { handler: Handler; params: string[] } | 'wrong_method' | null {
  let seen = false
  for (const r of table) {
    const m = r.re.exec(path)
    if (!m) continue
    seen = true
    if (r.method === method) return { handler: r.handler, params: m.slice(1).map(decodeURIComponent) }
  }
  return seen ? 'wrong_method' : null
}

export default {
  async fetch(req, env) {
    const url = new URL(req.url)
    // Static files never reach here (run_worker_first only covers /api/*), but stay safe if routing changes.
    if (!url.pathname.startsWith('/api/')) return env.ASSETS.fetch(req)

    let found: ReturnType<typeof route>
    try {
      found = route(req.method, url.pathname)
    } catch {
      return fail(404, 'not_found') // bad %-escape in the path
    }
    if (found === 'wrong_method') return fail(405, 'wrong_method')
    if (!found) return fail(404, 'not_found')

    const cfg = config(env)
    if (!cfg) return fail(503, 'not_set_up')

    try {
      return await found.handler(req, cfg, ...found.params)
    } catch (e) {
      if (e instanceof HttpError) return fail(e.status, e.code, e.extra)
      console.error('unhandled', req.method, url.pathname, e)
      return fail(500, 'cat_knocked_something_over')
    }
  },

  /**
   * Every 5 minutes (wrangler.toml): draw the circles whose draw time has come, and reveal the ones whose exchange
   * has. Both run in the database, so this costs the Worker almost nothing. It also keeps the free database awake.
   * The Big Fire: ask the AI about wishes still waiting for it, and delete them all when the season ends.
   */
  async scheduled(_event, env, ctx) {
    const cfg = config(env)
    if (!cfg) return
    ctx.waitUntil(Promise.all([
      rpc<{ drawn: number; waiting: number }>(cfg, 'api_draw_due')
        .then((r) => { if (r.drawn || r.waiting) console.log('draw day', r) })
        .catch((e) => console.error('draw day failed', e)),
      rpc<{ revealed: number }>(cfg, 'api_reveal_due')
        .then((r) => { if (r.revealed) console.log('reveal day', r) })
        .catch((e) => console.error('reveal day failed', e)),
      fireDue(cfg).catch((e) => console.error('big fire failed', e)),
    ]))
  },
} satisfies ExportedHandler<Env>

// ───────────────────────── handlers ─────────────────────────

/** Liveness + kill-switch state. Also what the 6-hourly GitHub Action pings to keep Supabase awake. */
async function health(_req: Request, cfg: Config) {
  const db = await rpc<{ ok: boolean; flags: Record<string, boolean> }>(cfg, 'api_health')
  return json({ ok: db.ok, flags: db.flags })
}

/** Who am I + my circles. Creates the profile on first sign-in. */
async function me(req: Request, cfg: Config) {
  const user = await verifyUser(req, cfg)
  return json(await rpc(cfg, 'api_me', { p_uid: user.id, p_email: user.email, p_name: user.name }))
}

async function setName(req: Request, cfg: Config) {
  const user = await verifyUser(req, cfg)
  const body = await readJson(req)
  if (typeof body.name !== 'string') throw new HttpError(400, 'name_required')
  return json(await rpc(cfg, 'api_set_name', { p_uid: user.id, p_name: body.name }))
}

import { verifyUser } from './auth'
import { rpc } from './db'
import { config, type Config, type Env } from './env'
import { fail, HttpError, json, readJson } from './http'

type Handler = (req: Request, cfg: Config) => Promise<Response>

const routes: Record<string, Handler> = {
  'GET /api/health': health,
  'GET /api/me': me,
  'POST /api/me/name': setName,
}

export default {
  async fetch(req, env) {
    const url = new URL(req.url)
    // Static files never reach here (run_worker_first only covers /api/*), but stay safe if routing changes.
    if (!url.pathname.startsWith('/api/')) return env.ASSETS.fetch(req)

    const handler = routes[`${req.method} ${url.pathname}`]
    if (!handler) return fail(404, 'not_found')

    const cfg = config(env)
    if (!cfg) return fail(503, 'not_set_up')

    try {
      return await handler(req, cfg)
    } catch (e) {
      if (e instanceof HttpError) return fail(e.status, e.code, e.extra)
      console.error('unhandled', req.method, url.pathname, e)
      return fail(500, 'cat_knocked_something_over')
    }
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

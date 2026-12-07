import type { Config } from './env'
import { HttpError } from './http'

// Most short codes are things the person can fix (400); these few mean something else.
const STATUS: Record<string, number> = { not_found: 404, invite_not_found: 404, not_organizer: 403, blocked: 403, device_unknown: 401 }

/**
 * Calls one of the `public.api_*` database functions through Supabase's REST endpoint, with the secret
 * key. Tables themselves are unreachable (private schema + row-level security).
 */
export async function rpc<T>(cfg: Config, fn: `api_${string}`, args: Record<string, unknown> = {}): Promise<T> {
  const headers: Record<string, string> = {
    apikey: cfg.secretKey,
    'content-type': 'application/json',
    accept: 'application/json',
  }
  // New secret keys (sb_secret_…) go in `apikey` only; the legacy service_role key is a JWT and also needs Bearer.
  if (!cfg.secretKey.startsWith('sb_secret_')) headers.authorization = `Bearer ${cfg.secretKey}`

  const res = await fetch(`${cfg.supabaseUrl}/rest/v1/rpc/${fn}`, {
    method: 'POST',
    headers,
    body: JSON.stringify(args),
  })
  const text = await res.text()
  if (res.ok) {
    const data = text ? JSON.parse(text) : null
    // Lookups that can be guessed answer {"error": …} instead of raising (so the attempt still counts toward limits)
    if (data && typeof data === 'object' && !Array.isArray(data) && typeof data.error === 'string' && Object.keys(data).length === 1) {
      throw new HttpError(STATUS[data.error] ?? 400, data.error)
    }
    return data as T
  }

  let err: { code?: string; message?: string; details?: string } = {}
  try {
    err = JSON.parse(text)
  } catch {
    /* not JSON */
  }
  // Our functions raise short codes for things the person can fix (see 0001_init.sql).
  if (err.message === 'slow_down') throw new HttpError(429, 'slow_down')
  if (err.code === '22023' && err.message) throw new HttpError(STATUS[err.message] ?? 400, err.message)
  if (err.code === '22001') throw new HttpError(400, 'too_long', { max: Number(err.details) || undefined })
  if (err.code === '23514' || err.code === '23505') throw new HttpError(400, 'not_allowed')
  console.error('db error', fn, res.status, err.code, err.message)
  throw new HttpError(502, 'db_unavailable')
}

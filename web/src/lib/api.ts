// The one API door: same address as the site, under /api.

export class ApiError extends Error {
  constructor(readonly status: number, readonly code: string, readonly extra: Record<string, unknown> = {}) {
    super(code)
  }
}

export interface MyCircle {
  id: string
  name: string
  organizer: boolean
  status: 'open' | 'drawn' | 'revealed' | 'closed'
  gifts: number
  draw_at: string
  exchange_at: string
  timezone: string
}

export interface Me {
  id: string
  name: string | null
  email: string
  blocked: boolean
  circles: MyCircle[]
  bigfire: boolean
}

export async function api<T>(path: string, init: { method?: string; body?: unknown; token?: string | null } = {}): Promise<T> {
  const headers: Record<string, string> = { accept: 'application/json' }
  if (init.token) headers.authorization = `Bearer ${init.token}`
  if (init.body !== undefined) headers['content-type'] = 'application/json'

  let res: Response
  try {
    res = await fetch(`/api${path}`, {
      method: init.method ?? (init.body === undefined ? 'GET' : 'POST'),
      headers,
      body: init.body === undefined ? undefined : JSON.stringify(init.body),
    })
  } catch {
    throw new ApiError(0, 'offline')
  }
  const data = (await res.json().catch(() => ({}))) as Record<string, unknown>
  if (!res.ok) {
    const { error, ...extra } = data
    throw new ApiError(res.status, typeof error === 'string' ? error : 'unknown', extra)
  }
  return data as T
}

/** What the cat says when something goes wrong. Says what happened and what to do. */
export function sayError(e: unknown): string {
  const code = e instanceof ApiError ? e.code : 'unknown'
  switch (code) {
    case 'offline': return "Can't reach Hearth. Check your connection and try again."
    case 'signed_out': return 'You were signed out. Sign in again to continue.'
    case 'name_required': return 'Type a name so people know who you are.'
    case 'too_long': return `That's a little long. Keep it under ${(e as ApiError).extra.max ?? 'the limit'} characters.`
    case 'not_set_up': return "Hearth's server isn't connected to its database yet."
    case 'db_unavailable': return 'Hearth is having trouble saving right now. Try again in a minute.'
    default: return 'Something went wrong on our side. Try again in a minute.'
  }
}

import { createRemoteJWKSet, decodeProtectedHeader, jwtVerify, type JWTPayload } from 'jose'
import type { Config } from './env'
import { HttpError } from './http'

export interface User {
  id: string
  email: string
  /** From Google sign-in, if any. People who sign in with an email code type their name later. */
  name: string | null
}

// One key set per isolate; jose caches the keys and refetches on an unknown key id.
let jwks: ReturnType<typeof createRemoteJWKSet> | null = null
let jwksIssuer = ''

/**
 * Checks the Supabase sign-in token sent as `Authorization: Bearer …`.
 * The user id and email used everywhere else come only from here, never from the request body.
 */
export async function verifyUser(req: Request, cfg: Config): Promise<User> {
  const m = /^Bearer\s+([A-Za-z0-9._~+/=-]+)$/.exec(req.headers.get('authorization') ?? '')
  if (!m?.[1]) throw new HttpError(401, 'signed_out')
  const token = m[1]
  const issuer = `${cfg.supabaseUrl}/auth/v1`

  let payload: JWTPayload
  try {
    const { alg } = decodeProtectedHeader(token)
    if (alg === 'HS256') {
      if (!cfg.jwtSecret) throw new Error('legacy token but no SUPABASE_JWT_SECRET')
      ;({ payload } = await jwtVerify(token, new TextEncoder().encode(cfg.jwtSecret), {
        issuer, audience: 'authenticated', algorithms: ['HS256'],
      }))
    } else {
      if (!jwks || jwksIssuer !== issuer) {
        jwks = createRemoteJWKSet(new URL(`${issuer}/.well-known/jwks.json`))
        jwksIssuer = issuer
      }
      ;({ payload } = await jwtVerify(token, jwks, { issuer, audience: 'authenticated', algorithms: ['ES256', 'RS256'] }))
    }
  } catch {
    throw new HttpError(401, 'signed_out')
  }

  if (typeof payload.sub !== 'string' || typeof payload.email !== 'string' || !payload.email) {
    throw new HttpError(401, 'signed_out')
  }
  if (payload.is_anonymous === true) throw new HttpError(401, 'signed_out')

  const meta = (payload.user_metadata ?? {}) as Record<string, unknown>
  const name = [meta.full_name, meta.name].find((v): v is string => typeof v === 'string' && v.trim() !== '') ?? null
  return { id: payload.sub, email: payload.email, name }
}

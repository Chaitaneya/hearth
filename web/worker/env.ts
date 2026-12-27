export interface Env {
  ASSETS: Fetcher
  /** https://<project-ref>.supabase.co */
  SUPABASE_URL?: string
  /** Supabase secret key (sb_secret_…), or the legacy service_role JWT. Only the Worker has it. */
  SUPABASE_SECRET_KEY?: string
  /** Only for projects still on the legacy shared JWT secret (HS256). New projects use signing keys (JWKS). */
  SUPABASE_JWT_SECRET?: string
  TURNSTILE_SECRET?: string
  /** Workers AI (free allowance): the safety check on Big Fire wishes. */
  AI?: Ai
  /** Tests only: a stand-in for the AI check. Never set in production. */
  GUARD_URL?: string
}

export interface Config {
  supabaseUrl: string
  secretKey: string
  jwtSecret?: string
  ai?: Ai
  guardUrl?: string
}

/** Returns null until the free accounts are set up, so the API can say so instead of crashing. */
export function config(env: Env): Config | null {
  if (!env.SUPABASE_URL || !env.SUPABASE_SECRET_KEY) return null
  return {
    supabaseUrl: env.SUPABASE_URL.replace(/\/+$/, ''),
    secretKey: env.SUPABASE_SECRET_KEY,
    jwtSecret: env.SUPABASE_JWT_SECRET || undefined,
    ai: env.AI,
    guardUrl: env.GUARD_URL || undefined,
  }
}

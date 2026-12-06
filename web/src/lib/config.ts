// Public settings baked into the page at build time (web/.env). None of these are secrets.

const env = import.meta.env

export const SUPABASE_URL = (env.VITE_SUPABASE_URL as string | undefined)?.replace(/\/+$/, '') ?? ''
export const SUPABASE_KEY = (env.VITE_SUPABASE_PUBLISHABLE_KEY as string | undefined) ?? ''
export const TURNSTILE_SITE_KEY = (env.VITE_TURNSTILE_SITE_KEY as string | undefined) ?? ''

/**
 * Email codes need an email sender (Gmail SMTP in Supabase). Off until one is set up: then it's Google sign-in
 * only, and people without a Google account make one with any email address (Google checks that email for us).
 */
export const EMAIL_CODES = env.VITE_EMAIL_CODES === 'on'

/** False until the free Supabase project exists and web/.env is filled in. */
export const signInReady = /^https:\/\/[a-z0-9-]+\.supabase\.co$/.test(SUPABASE_URL) && SUPABASE_KEY.length > 20

export const INSTALL_COMMAND =
  'curl -fsSL https://raw.githubusercontent.com/Chaitaneya/hearth/main/scripts/install.sh | bash'

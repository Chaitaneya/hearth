// Supabase Auth, loaded only on pages that need sign-in (keeps the landing page light).
import { AuthClient, type Session } from '@supabase/auth-js'
import { SUPABASE_KEY, SUPABASE_URL } from './config'

type Client = InstanceType<typeof AuthClient>
let client: Client | null = null

export function auth(): Client {
  client ??= new AuthClient({
    url: `${SUPABASE_URL}/auth/v1`,
    headers: { apikey: SUPABASE_KEY },
    storageKey: 'hearth-auth',
    flowType: 'pkce',
    detectSessionInUrl: true,
    persistSession: true,
    autoRefreshToken: true,
  })
  return client
}

/** Current session (also finishes a Google sign-in when we land back here with ?code=…). */
export async function currentSession(): Promise<Session | null> {
  const { data } = await auth().getSession()
  // Tidy the address bar after the Google round trip.
  const url = new URL(location.href)
  if (url.searchParams.has('code') || url.searchParams.has('error_description')) {
    url.searchParams.delete('code')
    url.searchParams.delete('error')
    url.searchParams.delete('error_code')
    url.searchParams.delete('error_description')
    history.replaceState(null, '', url.pathname + url.search + url.hash)
  }
  return data.session
}

export async function accessToken(): Promise<string | null> {
  return (await currentSession())?.access_token ?? null
}

export function googleSignIn() {
  const back = location.origin + location.pathname + location.search
  return auth().signInWithOAuth({ provider: 'google', options: { redirectTo: back } })
}

export function sendCode(email: string, captchaToken?: string) {
  return auth().signInWithOtp({ email, options: { shouldCreateUser: true, captchaToken } })
}

export function verifyCode(email: string, token: string) {
  return auth().verifyOtp({ email, token, type: 'email' })
}

export function signOut() {
  return auth().signOut({ scope: 'local' })
}

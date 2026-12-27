// The local stack behind test/run-local.sh: fake Supabase + `wrangler dev` on :8790, three people
// (Olivia, Riya, Arjun), and one line per person to paste in the browser console to be signed in as them.
import { spawn } from 'node:child_process'
import { writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { configWithoutAi, psql, startFakeSupabase } from './fake-supabase.mjs'

const SECRET = 'sb_secret_local_only'
const fake = await startFakeSupabase({ port: 54410, secret: SECRET })

const people = [
  { sub: '00000000-0000-0000-0000-0000000000a1', email: 'olivia@example.com', name: 'Olivia' },
  { sub: '00000000-0000-0000-0000-0000000000b2', email: 'riya@example.com', name: 'Riya Sharma' },
  { sub: '00000000-0000-0000-0000-0000000000c3', email: 'arjun@example.com', name: 'Arjun' },
  { sub: '00000000-0000-0000-0000-0000000000d4', email: 'dani@example.com', name: 'Dani' },
  { sub: '00000000-0000-0000-0000-0000000000e5', email: 'esha@example.com', name: 'Esha' },
  { sub: '00000000-0000-0000-0000-0000000000f6', email: 'farid@example.com', name: 'Farid' },
]
await psql([], `insert into auth.users values ${people.map((p) => `('${p.sub}', '${p.email}')`).join(', ')} on conflict do nothing;`)

console.log('\nSign in by pasting one of these in the browser console on http://localhost:8790, then reload:\n')
const now = Math.floor(Date.now() / 1000)
const sessions = {}
for (const p of people) {
  const meta = { full_name: p.name }
  const access = await fake.token({ email: p.email, user_metadata: meta }, { sub: p.sub, exp: '12h' })
  const session = {
    access_token: access, token_type: 'bearer', expires_in: 43200, expires_at: now + 43200, refresh_token: 'local',
    user: { id: p.sub, aud: 'authenticated', role: 'authenticated', email: p.email, user_metadata: meta, app_metadata: { provider: 'google' }, created_at: new Date().toISOString() },
  }
  console.log(`SESSION ${p.name.split(' ')[0]}: localStorage.setItem('hearth-auth', ${JSON.stringify(JSON.stringify(session))})`)
  sessions[p.name.split(' ')[0]] = session
}
// For scripted browser checks: every session in one line.
console.log(`SESSIONS ${JSON.stringify(sessions)}`)
// …and in a temp file, for scripts that drive the local stack (local test sign-ins for this fake server only)
writeFileSync(join(tmpdir(), 'hearth-local-sessions.json'), JSON.stringify(sessions))

const worker = spawn('npx', ['wrangler', 'dev', '--config', configWithoutAi('.'), '--port', '8790',
  '--var', `SUPABASE_URL:http://127.0.0.1:54410`, '--var', `SUPABASE_SECRET_KEY:${SECRET}`, '--var', `GUARD_URL:http://127.0.0.1:54410/guard`,
  '--show-interactive-dev-session=false'], {
  env: { ...process.env, WRANGLER_SEND_METRICS: 'false', CI: '1' },
  stdio: ['ignore', 'inherit', 'inherit'],
})
const stop = () => { worker.kill('SIGTERM'); fake.close(); process.exit(0) }
process.on('SIGTERM', stop)
process.on('SIGINT', stop)
worker.on('exit', stop)

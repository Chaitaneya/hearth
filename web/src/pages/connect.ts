import '../main'
import { sayError } from '../lib/api'
import { call } from '../lib/circle'
import { INSTALL_COMMAND } from '../lib/config'
import { signedIn } from '../lib/flow'
import { h, toast } from '../lib/ui'

document.getElementById('install')!.textContent = INSTALL_COMMAND
document.getElementById('copy')!.addEventListener('click', async () => {
  try {
    await navigator.clipboard.writeText(INSTALL_COMMAND)
    toast('Copied. Paste it into Terminal.')
  } catch {
    toast('Select the line and copy it by hand.')
  }
})

interface Mac { id: string; label: string | null; created_at: string; last_seen_at: string | null }
const next = document.getElementById('next')!
const ago = (iso: string | null) => {
  if (!iso) return 'not synced yet'
  const m = Math.round((Date.now() - Date.parse(iso)) / 60000)
  return m < 2 ? 'synced just now' : m < 60 ? `synced ${m} min ago` : m < 48 * 60 ? `synced ${Math.round(m / 60)} h ago` : `synced ${Math.round(m / 1440)} days ago`
}

async function macsList(): Promise<HTMLElement> {
  let macs: Mac[] = []
  try { macs = await call<Mac[]>('/devices') } catch { /* shown as empty */ }
  if (!macs.length) return h('p', { class: 'hint' }, 'No Macs connected yet.')
  return h('ul', { class: 'people' }, ...macs.map((m) => {
    const off = h('button', { class: 'btn btn--link', type: 'button' }, 'Disconnect')
    off.addEventListener('click', async () => {
      off.setAttribute('disabled', '')
      try {
        await call(`/devices/${m.id}/revoke`, { body: {} })
        toast('Disconnected. That Mac keeps its fireplace, but no missions arrive there.')
        render()
      } catch (e) { toast(sayError(e), 4000); off.removeAttribute('disabled') }
    })
    return h('li', { class: 'person' }, h('span', { class: 'person__name' }, m.label ?? 'A Mac'), h('span', { class: 'person__wish' }, ago(m.last_seen_at)), off)
  }))
}

async function render(waiting?: { code: string; link: string; since: number }) {
  const btn = h('button', { class: 'btn btn--block', type: 'button' }, 'Connect my Mac')
  btn.addEventListener('click', start)
  const parts: (Node | null)[] = [btn]
  if (waiting) {
    parts.push(h('div', { class: 'say say--ok', role: 'status' },
      h('p', {}, h('strong', {}, 'Opening Hearth… '), 'If your browser asks, choose “Open Hearth”.'),
      h('p', {}, 'Didn’t open? Make sure Hearth is running (you’ll see the fireplace), then click its fireplace icon in the menu bar → ',
        h('strong', {}, 'Secret Santa → Enter Connect Code…'), ' and type:'),
      h('p', { class: 'connect-code' }, waiting.code),
      h('p', { class: 'hint' }, 'The code works once, for 10 minutes.')))
  }
  parts.push(h('h2', { class: 'sub' }, 'Your Macs'), await macsList())
  next.replaceChildren(...parts.filter((x): x is Node => !!x))
}

async function start(this: HTMLButtonElement) {
  this.setAttribute('disabled', '')
  try {
    const before = (await call<Mac[]>('/devices')).map((m) => m.id)
    const c = await call<{ code: string; link: string }>('/connect/start', { body: {} })
    await render({ ...c, since: Date.now() })
    location.href = c.link
    // watch for the Mac to show up (up to 3 minutes)
    for (let i = 0; i < 60; i++) {
      await new Promise((r) => setTimeout(r, 3000))
      const now = await call<Mac[]>('/devices').catch(() => [] as Mac[])
      const fresh = now.find((m) => !before.includes(m.id))
      if (fresh) {
        toast(`Connected. ${fresh.label ?? 'Your Mac'} will get your missions on draw day.`, 5000)
        await render()
        return
      }
    }
  } catch (e) {
    toast(sayError(e), 4000)
    this.removeAttribute('disabled')
  }
}

const box = document.getElementById('signin')!
box.before(h('p', { class: 'hint', id: 'connect-why' }, 'Sign in with the same Google account you used for your circle.'))
await signedIn()
document.getElementById('connect-why')?.remove()
await render()

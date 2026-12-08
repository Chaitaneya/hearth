// Circles on the website: their shapes, how dates and budgets are written, and sharing.
import { api, type ApiError } from './api'
import { h, toast } from './ui'

export interface CircleCard {
  id: string
  name: string
  organizer: string | null
  members: number
  gifts: number
  exchange_at: string
  draw_at: string
  drawn_at?: string | null
  revealed_at?: string | null
  timezone: string
  budget_amount: number | null
  budget_currency: string | null
  reveal: 'everyone' | 'both_agree'
  status: 'open' | 'drawn' | 'revealed' | 'closed'
}

export interface Answers {
  display_name: string
  wish: string | null
  wish_status: 'pending' | 'ok' | 'held' | 'hidden'
  likes: string[]
  dislikes: string[]
  wishlist_url: string | null
  linkedin: string | null
  x: string | null
  instagram: string | null
  reveal_ok: boolean | null
  joined_at: string
}

export interface Person { id: string; name: string; has_wish: boolean; joined_at: string; is_me: boolean }

export interface CircleView {
  circle: CircleCard
  invite_code: string
  organizer: boolean
  me: Answers | null
  draw_waiting: string | null
  min_people: number
  people?: Person[]
  /** Organizer only, after the draw: how many have opened their mission, and whether names can be drawn again. */
  opened?: number
  can_redraw?: boolean
  /** Organizer only, after the draw: how many gifts their Santas say they have (a count, never whose). */
  gifts_ready?: number
  gifts_total?: number
}

/** Settings as the API takes them (start and change). */
export interface Settings {
  name: string
  gifts: number
  exchange_at: string
  timezone: string
  draw_at: string | null
  budget_amount: number | null
  budget_currency: string | null
  reveal: 'everyone' | 'both_agree'
}

/** API calls with a fresh sign-in token (tokens last an hour; the auth client refreshes them). */
export async function call<T>(path: string, init: { method?: string; body?: unknown } = {}): Promise<T> {
  const { accessToken } = await import('./auth')
  return api<T>(path, { ...init, token: await accessToken() })
}

export const inviteUrl = (code: string) => `${location.origin}/join/${code}`

// ───────── time zones ─────────

export const myZone = () => Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC'

export function zones(): string[] {
  const all = (Intl as { supportedValuesOf?: (k: string) => string[] }).supportedValuesOf?.('timeZone') ?? []
  const list = new Set([myZone(), ...all, 'UTC'])
  return [...list]
}

/** Minutes the zone is ahead of UTC at that instant. */
function offset(zone: string, at: number): number {
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone: zone, hourCycle: 'h23', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit',
  }).formatToParts(new Date(at))
  const n = (t: string) => Number(parts.find((p) => p.type === t)?.value)
  return (Date.UTC(n('year'), n('month') - 1, n('day'), n('hour'), n('minute'), n('second')) - at) / 60000
}

/** "2026-12-24" + "18:00" in Asia/Kolkata → the UTC instant, as ISO. */
export function zonedToIso(date: string, time: string, zone: string): string | null {
  const d = /^(\d{4})-(\d{2})-(\d{2})$/.exec(date)
  const t = /^(\d{2}):(\d{2})$/.exec(time)
  if (!d || !t) return null
  const wall = Date.UTC(+d[1]!, +d[2]! - 1, +d[3]!, +t[1]!, +t[2]!)
  let at = wall - offset(zone, wall) * 60000
  at = wall - offset(zone, at) * 60000 // once more, in case the guess crossed a clock change
  return new Date(at).toISOString()
}

/** The other way: an instant → { date, time } on the wall clock in that zone (for prefilling forms). */
export function isoToZoned(iso: string, zone: string): { date: string; time: string } {
  const at = Date.parse(iso)
  const local = new Date(at + offset(zone, at) * 60000)
  const p2 = (n: number) => String(n).padStart(2, '0')
  return {
    date: `${local.getUTCFullYear()}-${p2(local.getUTCMonth() + 1)}-${p2(local.getUTCDate())}`,
    time: `${p2(local.getUTCHours())}:${p2(local.getUTCMinutes())}`,
  }
}

/** "Thu 24 Dec, 6:00 pm" in the circle's zone (with the zone's short name when it isn't yours). */
export function when(iso: string, zone: string, withTime = true): string {
  const opts: Intl.DateTimeFormatOptions = { timeZone: zone, weekday: 'short', day: 'numeric', month: 'short' }
  if (withTime) Object.assign(opts, { hour: 'numeric', minute: '2-digit' })
  if (withTime && zone !== myZone()) opts.timeZoneName = 'short'
  return new Intl.DateTimeFormat(undefined, opts).format(new Date(iso))
}

// ───────── money ─────────

export const CURRENCIES = ['INR', 'USD', 'EUR', 'GBP', 'CAD', 'AUD', 'SGD', 'AED', 'JPY', 'CHF', 'SEK', 'NZD', 'ZAR', 'BRL', 'MXN']

/** A good first guess from where you are. */
export function guessCurrency(zone = myZone()): string {
  if (/^Asia\/(Kolkata|Calcutta)$/.test(zone)) return 'INR'
  if (zone === 'Europe/London') return 'GBP'
  if (/^Europe\/(Zurich)$/.test(zone)) return 'CHF'
  if (/^Europe\/Stockholm$/.test(zone)) return 'SEK'
  if (zone.startsWith('Europe/')) return 'EUR'
  if (/^America\/(Toronto|Vancouver|Edmonton|Winnipeg|Halifax|Regina|St_Johns)$/.test(zone)) return 'CAD'
  if (/^America\/(Sao_Paulo|Bahia|Fortaleza|Recife|Manaus)$/.test(zone)) return 'BRL'
  if (/^America\/(Mexico_City|Monterrey|Tijuana|Cancun)$/.test(zone)) return 'MXN'
  if (zone.startsWith('Australia/')) return 'AUD'
  if (zone === 'Pacific/Auckland') return 'NZD'
  if (zone === 'Asia/Singapore') return 'SGD'
  if (zone === 'Asia/Dubai') return 'AED'
  if (zone === 'Asia/Tokyo') return 'JPY'
  if (zone === 'Africa/Johannesburg') return 'ZAR'
  return 'USD'
}

export function money(amount: number | null, currency: string | null): string {
  if (amount === null || !currency) return 'No budget'
  try {
    return new Intl.NumberFormat(undefined, { style: 'currency', currency, maximumFractionDigits: 0 }).format(amount)
  } catch {
    return `${amount} ${currency}`
  }
}

// ───────── sharing ─────────

export function shareText(c: CircleCard, code: string): string {
  return `🎅 You're invited to our Secret Santa, “${c.name}”! Join and write your wish before ${when(c.draw_at, c.timezone, false)}: ${inviteUrl(code)}`
}

/** Link box with Copy, plus Share (phones) and WhatsApp. */
export function shareBox(c: CircleCard, code: string): HTMLElement {
  const url = inviteUrl(code)
  const copy = async (text: string, said: string) => {
    try {
      await navigator.clipboard.writeText(text)
      toast(said)
    } catch {
      toast('Couldn’t copy. Press and hold the link to copy it.')
    }
  }
  const buttons: Node[] = [
    h('button', { class: 'btn btn--paper', type: 'button', onclick: () => copy(shareText(c, code), 'Message copied. Paste it in your group chat.') }, 'Copy invite message'),
    h('a', { class: 'btn btn--paper', href: `https://wa.me/?text=${encodeURIComponent(shareText(c, code))}`, target: '_blank', rel: 'noopener' }, 'WhatsApp'),
  ]
  if ('share' in navigator) {
    buttons.unshift(h('button', {
      class: 'btn', type: 'button',
      onclick: () => navigator.share({ title: c.name, text: shareText(c, code) }).catch(() => {}),
    }, 'Share'))
  }
  return h('div', {},
    h('div', { class: 'code-block' },
      h('code', {}, url),
      h('button', { type: 'button', onclick: () => copy(url, 'Link copied') }, 'Copy')),
    h('div', { class: 'row' }, ...buttons),
  )
}

// ───────── calendar ─────────

/** A one-event calendar file for the exchange (works with Google, Apple and Outlook calendars). */
export function calendarLink(c: CircleCard): HTMLAnchorElement {
  const stamp = (iso: string) => new Date(iso).toISOString().replace(/[-:]/g, '').replace(/\.\d{3}/, '')
  const esc = (s: string) => s.replace(/[\\;,]/g, (m) => `\\${m}`).replace(/\n/g, '\\n')
  const end = new Date(Date.parse(c.exchange_at) + 60 * 60000).toISOString()
  const ics = [
    'BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:-//Hearth//Secret Santa//EN', 'BEGIN:VEVENT',
    `UID:${c.id}@hearth`, `DTSTAMP:${stamp(new Date().toISOString())}`,
    `DTSTART:${stamp(c.exchange_at)}`, `DTEND:${stamp(end)}`,
    `SUMMARY:${esc(`🎁 Secret Santa: ${c.name}`)}`,
    `DESCRIPTION:${esc(`Gift exchange for ${c.name}. Budget: ${money(c.budget_amount, c.budget_currency)}.`)}`,
    'BEGIN:VALARM', 'TRIGGER:-P1D', 'ACTION:DISPLAY', 'DESCRIPTION:Secret Santa tomorrow. Gift wrapped?', 'END:VALARM',
    'END:VEVENT', 'END:VCALENDAR',
  ].join('\r\n')
  const a = h('a', { class: 'btn btn--paper', download: 'secret-santa.ics' }, 'Add to calendar')
  a.href = URL.createObjectURL(new Blob([ics], { type: 'text/calendar' }))
  return a
}

// ───────── small shared pieces ─────────

/** A pick-one row of pixel chips (radio buttons underneath, so keyboards and screen readers work). */
export function choice<T extends string | number>(
  name: string, options: { value: T; label: string; hint?: string }[], value: T, onChange?: (v: T) => void,
): { el: HTMLElement; get: () => T } {
  let current = value
  const el = h('div', { class: 'choices', role: 'radiogroup' })
  for (const o of options) {
    const id = `${name}-${o.value}`
    const input = h('input', { type: 'radio', name, id, value: String(o.value), checked: o.value === value, class: 'sr-only' })
    input.addEventListener('change', () => {
      current = o.value
      onChange?.(o.value)
    })
    el.append(h('label', { class: 'choice', for: id }, input,
      h('span', { class: 'choice__label' }, o.label), o.hint ? h('span', { class: 'choice__hint' }, o.hint) : null))
  }
  return { el, get: () => current }
}

export function field(label: string, control: HTMLElement, hint?: string): HTMLElement {
  const id = control.id || `f-${Math.random().toString(36).slice(2, 8)}`
  control.id = id
  return h('div', { class: 'field' },
    h('label', { class: 'field__label', for: id }, label), control, hint ? h('p', { class: 'hint' }, hint) : null)
}

export function errorLine(e: unknown, say: (e: unknown) => string): HTMLElement {
  return h('p', { class: 'say', role: 'alert' }, say(e as ApiError))
}

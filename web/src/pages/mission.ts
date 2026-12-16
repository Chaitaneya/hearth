import '../main'
import { sayError } from '../lib/api'
import { calendarLink, call, money, when, type CircleCard } from '../lib/circle'
import { catSays, next, signedIn } from '../lib/flow'
import { desk, mailbox, unseenNotes, type Note, type NoteToday } from '../lib/notes'
import { h } from '../lib/ui'

// /mission: who you're Secret Santa for, for people without a Mac (and anyone who'd rather look here).
// Read-only. Each mission starts as a wrapped gift; opening it tells the organizer's count (never who has whom).
// Under each mission: "I have their gift" and today's note to your giftee. Notes from your own Santa arrive as
// sealed envelopes. On exchange day a gold gift appears too: who your own Secret Santa was (never anyone else's).

interface Giftee {
  name: string
  wish: string | null
  wish_waiting: boolean
  likes: string[]
  dislikes: string[]
  wishlist_url: string | null
  linkedin: string | null
  x: string | null
  instagram: string | null
}
interface Mission {
  loop: number; opened: boolean; giftee: Giftee
  gift_ready: boolean; notes_off: boolean; note_today: NoteToday | null
}
/** Once revealed: your Santa in each loop, by name, or hidden (both_agree and not both said yes). */
interface Santa { loop: number; name?: string; hidden?: true }
interface Drawn { circle: CircleCard; missions: Mission[]; santas?: Santa[]; chose_mystery: boolean; notes: Note[]; muted_loops: number[] }

/** Notes and "I have their gift" are for the weeks before the exchange. */
const before = (c: CircleCard) => c.status === 'drawn' && Date.parse(c.exchange_at) > Date.now()
/** An opened mission, and under it the Santa's desk. */
const opened = (c: CircleCard, m: Mission, of: number, pop = false): Node[] => {
  const shown = card(c, m, of)
  if (pop) shown.classList.add('mission--pop')
  return before(c) ? [shown, desk(c, m)] : [shown]
}

const IDEAS = 'No wish yet. Safe bets within the budget: something cozy, a good snack box, a plant, or a nice notebook.'

function card(c: CircleCard, m: Mission, of: number) {
  const g = m.giftee
  const socials = [
    g.linkedin && h('a', { href: `https://www.linkedin.com/in/${encodeURIComponent(g.linkedin)}`, target: '_blank', rel: 'noopener noreferrer' }, 'LinkedIn'),
    g.x && h('a', { href: `https://x.com/${encodeURIComponent(g.x)}`, target: '_blank', rel: 'noopener noreferrer' }, 'X'),
    g.instagram && h('a', { href: `https://www.instagram.com/${encodeURIComponent(g.instagram)}`, target: '_blank', rel: 'noopener noreferrer' }, 'Instagram'),
  ].filter((x): x is HTMLAnchorElement => !!x)
  return h('div', { class: 'mission mission--page' },
    h('span', { class: 'mission__tag' }, of > 1 ? `Mission ${m.loop} of ${of}` : 'Your mission'),
    h('p', { class: 'mission__lead' }, 'You’re Secret Santa for'),
    h('p', { class: 'mission__name' }, g.name),
    h('p', { class: 'mission__wish' }, g.wish ? `“${g.wish}”` : g.wish_waiting ? 'Their wish is still with the elves. Check back soon.' : IDEAS),
    h('p', { class: 'mission__meta' },
      g.likes.length ? h('span', {}, `Loves: ${g.likes.join(', ')}`) : null,
      g.dislikes.length ? h('span', {}, `Not: ${g.dislikes.join(', ')}`) : null,
      h('span', {}, c.budget_amount === null ? 'No budget' : `Budget ${money(c.budget_amount, c.budget_currency)}`),
      h('span', {}, `Exchange ${when(c.exchange_at, c.timezone, false)}`)),
    g.wishlist_url || socials.length
      ? h('p', { class: 'mission__links' },
          g.wishlist_url ? h('a', { href: g.wishlist_url, target: '_blank', rel: 'noopener noreferrer' }, 'Their wishlist') : null,
          ...socials)
      : null,
  )
}

/** A wrapped gift you click to open. */
function wrapped(c: CircleCard, m: Mission, of: number) {
  const box = h('div', { class: 'wrapped' })
  const open = h('button', { class: 'gift-btn', type: 'button' },
    h('span', { class: 'gift-btn__box', 'aria-hidden': 'true' }),
    h('span', {}, of > 1 ? `Open mission ${m.loop} of ${of}` : 'Open your mission'))
  open.addEventListener('click', async () => {
    open.setAttribute('disabled', '')
    try {
      await call(`/missions/${c.id}/open`, { body: { loop: m.loop } })
      m.opened = true
      box.replaceWith(...opened(c, m, of, true))
    } catch (e) {
      open.removeAttribute('disabled')
      box.append(h('p', { class: 'say', role: 'alert' }, sayError(e)))
    }
  })
  box.append(open)
  return box
}

// ───────── the reveal ─────────

/** "Arjun", "Arjun & Riya", "Arjun, Riya & Dani" */
const together = (names: string[]) => names.length < 2 ? names.join('') : `${names.slice(0, -1).join(', ')} & ${names[names.length - 1]}`
const named = (d: Drawn) => (d.santas ?? []).flatMap((s) => (s.name ? [s.name] : []))
/** This browser has opened this reveal (with these names) before. */
const seenKey = (d: Drawn) => `hearth.reveal.${d.circle.id}`
const seen = (d: Drawn) => { try { return localStorage.getItem(seenKey(d)) === named(d).join('|') } catch { return false } }

function revealCard(d: Drawn) {
  const santas = d.santas ?? []
  const names = named(d)
  const hidden = santas.length - names.length
  const plural = santas.length > 1
  return h('div', { class: 'mission mission--page mission--reveal' },
    h('span', { class: 'mission__tag' }, 'The reveal'),
    h('p', { class: 'mission__lead' }, names.length ? (names.length > 1 ? 'Your Secret Santas were…' : 'Your Secret Santa was…') : plural ? 'Your Secret Santas' : 'Your Secret Santa'),
    names.length
      ? h('p', { class: 'mission__name' }, `${together(names)}!`)
      : h('p', { class: 'mission__name mission__name--quiet' }, plural ? 'stay a mystery ✨' : 'stays a mystery ✨'),
    names.length && hidden
      ? h('p', { class: 'mission__wish' }, hidden === 1 ? '…and one more who stays a mystery ✨' : `…and ${hidden} more who stay a mystery ✨`)
      : null,
    names.length
      ? h('p', { class: 'mission__wish' }, names.length > 1 ? 'Time to thank them. 🎁' : `Time to thank ${names[0]}. 🎁`)
      : d.chose_mystery ? h('p', { class: 'mission__wish' }, 'You chose to keep it a mystery in this circle.') : null,
  )
}

/** A few pixel sparks falling around the card as it opens. */
function confetti(into: HTMLElement) {
  if (matchMedia('(prefers-reduced-motion: reduce)').matches) return
  const colors = ['var(--gold)', 'var(--hat)', 'var(--pine)', '#7ec8ff', '#fff']
  const box = h('div', { class: 'confetti', 'aria-hidden': 'true' })
  for (let i = 0; i < 28; i++) {
    const bit = h('i', {})
    bit.style.cssText = `--x:${Math.round(Math.random() * 100)}%;--dx:${Math.round(Math.random() * 120 - 60)}px;` +
      `--fall:${Math.round(140 + Math.random() * 160)}px;--d:${(Math.random() * 0.35).toFixed(2)}s;--c:${colors[i % colors.length]}`
    box.append(bit)
  }
  into.append(box)
  setTimeout(() => box.remove(), 2400)
}

/** The gold gift: who your Secret Santa was. Opening it is only remembered in this browser.
 *  `opened` runs when it's unwrapped, so the notes below can sign with the name at the same moment. */
function revealGift(d: Drawn, opened: () => void) {
  const card = revealCard(d)
  if (!named(d).length || seen(d)) return card
  const box = h('div', { class: 'wrapped' })
  const open = h('button', { class: 'gift-btn gift-btn--gold', type: 'button' },
    h('span', { class: 'gift-btn__box', 'aria-hidden': 'true' }),
    h('span', {}, (d.santas ?? []).length > 1 ? 'Open the reveal: who were your Santas?' : 'Open the reveal: who was your Santa?'))
  open.addEventListener('click', () => {
    try { localStorage.setItem(seenKey(d), named(d).join('|')) } catch { /* private mode: it just stays wrapped next time */ }
    card.classList.add('mission--pop')
    box.replaceWith(card)
    confetti(card)
    opened()
    if (!drawn.some((x) => named(x).length && !seen(x))) catSays('Merry Christmas! 🎄', 'Only you see who your own Santa was. Nobody ever sees the whole list.')
  })
  box.append(open)
  return box
}

/** Before the reveal: what will happen on exchange day. */
function revealNote(d: Drawn) {
  const day = when(d.circle.exchange_at, d.circle.timezone, false)
  return h('p', { class: 'note' }, d.circle.reveal === 'everyone'
    ? `On exchange day (${day}) you’ll find out who your Secret Santa was.`
    : d.chose_mystery
      ? 'You chose to keep your Santa a mystery in this circle. Changed your mind? Open your invite link again and tick the reveal box.'
      : `On exchange day (${day}), if you and your Santa both said yes, you’ll find out who they were.`)
}

const { me } = await signedIn()
let drawn: Drawn[] = []
try {
  drawn = await call<Drawn[]>('/missions')
} catch (e) {
  catSays('Couldn’t open your missions.', sayError(e))
}
const waiting = me.circles.filter((c) => c.status === 'open')

if (!me.circles.length) {
  catSays('You’re not in a circle yet.', 'Open the invite link someone sent you to join one.')
} else if (!drawn.length) {
  catSays(`Hi ${me.name}!`, 'Names haven’t been drawn yet. On draw day, a wrapped gift appears here for each circle.')
} else if (drawn.some((d) => named(d).length && !seen(d))) {
  catSays('The Santas are revealed. 🎉', 'Open the gold gift to see who your Secret Santa was.')
} else if (drawn.some((d) => unseenNotes({ ...d, notes: d.notes ?? [], muted_loops: [] }))) {
  catSays('A note came by sleigh.', 'Your Secret Santa wrote to you. It’s waiting below, still sealed.')
} else {
  catSays(drawn.some((d) => d.missions.some((m) => !m.opened)) ? 'The sleigh came by.' : 'Your missions.',
    'Only you can see these. Not even the organizer knows who has whom.')
}

next(
  ...drawn.flatMap((d) => {
    const revealed = d.circle.status === 'revealed'
    // Notes sign with your Santa's name only once you've unwrapped the gold gift, so they can't spoil it.
    const notes = () => mailbox({ ...d, notes: d.notes ?? [], muted_loops: d.muted_loops ?? [],
      santas: named(d).length && !seen(d) ? undefined : d.santas })
    let box = notes()
    const unwrapped = () => { const next = notes(); box.replaceWith(next); box = next }
    return [
      h('h2', { class: 'sub' }, d.circle.name),
      revealed && d.santas?.length ? revealGift(d, unwrapped) : null,
      ...d.missions.flatMap((m) => (m.opened ? opened(d.circle, m, d.missions.length) : [wrapped(d.circle, m, d.missions.length)])),
      box,
      revealed ? null : revealNote(d),
      revealed ? null : h('div', { class: 'row' }, calendarLink(d.circle)),
    ]
  }),
  ...waiting.map((c) => h('p', { class: 'note' }, `${c.name}: names get drawn on ${when(c.draw_at, c.timezone)}.`)),
)

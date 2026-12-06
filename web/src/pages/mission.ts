import '../main'
import { sayError } from '../lib/api'
import { calendarLink, call, money, when, type CircleCard } from '../lib/circle'
import { catSays, next, signedIn } from '../lib/flow'
import { h } from '../lib/ui'

// /mission: who you're Secret Santa for, for people without a Mac (and anyone who'd rather look here).
// Read-only. Each mission starts as a wrapped gift; opening it tells the organizer's count (never who has whom).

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
interface Mission { loop: number; opened: boolean; giftee: Giftee }
interface Drawn { circle: CircleCard; missions: Mission[] }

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
      const shown = card(c, m, of)
      shown.classList.add('mission--pop')
      box.replaceWith(shown)
    } catch (e) {
      open.removeAttribute('disabled')
      box.append(h('p', { class: 'say', role: 'alert' }, sayError(e)))
    }
  })
  box.append(open)
  return box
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
} else {
  catSays(drawn.some((d) => d.missions.some((m) => !m.opened)) ? 'The sleigh came by.' : 'Your missions.',
    'Only you can see these. Not even the organizer knows who has whom.')
}

next(
  ...drawn.flatMap((d) => [
    h('h2', { class: 'sub' }, d.circle.name),
    ...d.missions.map((m) => (m.opened ? card(d.circle, m, d.missions.length) : wrapped(d.circle, m, d.missions.length))),
    h('div', { class: 'row' }, calendarLink(d.circle)),
  ]),
  ...waiting.map((c) => h('p', { class: 'note' }, `${c.name}: names get drawn on ${when(c.draw_at, c.timezone)}.`)),
)

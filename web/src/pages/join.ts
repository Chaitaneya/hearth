import '../main'
import { api, ApiError, sayError } from '../lib/api'
import {
  calendarLink, call, field, money, when,
  type Answers, type CircleCard, type CircleView,
} from '../lib/circle'
import { INSTALL_COMMAND } from '../lib/config'
import { catSays, next, signedIn, toTop } from '../lib/flow'
import { h, toast } from '../lib/ui'

// /join/ember-otter-4821
const code = decodeURIComponent(location.pathname.split('/')[2] ?? '').toLowerCase()

function broken(title: string, lead: string) {
  catSays(title, lead)
  document.getElementById('signin')!.replaceChildren()
  next(h('p', {}, h('a', { class: 'btn btn--paper', href: '/' }, 'Back to the fire')))
}

/** The invite as a little card: who, when, how much. */
function inviteCard(c: CircleCard, mine = false) {
  return h('div', { class: 'invite' },
    h('p', { class: 'invite__from' }, mine ? 'Your circle' : c.organizer ? `${c.organizer} invited you to` : 'You’re invited to'),
    h('p', { class: 'invite__name' }, c.name),
    h('p', { class: 'tags' },
      h('span', {}, `🎁 ${when(c.exchange_at, c.timezone)}`),
      h('span', {}, money(c.budget_amount, c.budget_currency)),
      c.gifts > 1 ? h('span', {}, `${c.gifts} gifts each`) : null,
      h('span', {}, c.members === 1 ? '1 person' : c.status === 'open' ? `${c.members} people so far` : `${c.members} people`)),
  )
}

async function start(preview: CircleCard) {
  catSays('You’re invited to a circle.', 'Sign in to join. Then tell your Secret Santa what would make you smile.')
  document.getElementById('title')!.after(inviteCard(preview))
  document.title = `${preview.name} · Hearth`

  const { me } = await signedIn()
  const mine = me.circles.find((c) => c.id === preview.id)
  const late = !mine && preview.status === 'drawn' && Date.parse(preview.exchange_at) > Date.now()
  if (!mine && preview.status !== 'open' && !late) {
    catSays('This circle’s gift exchange is over.', 'It can’t take new people now. Ask the organizer about next time!')
    return
  }
  let view: CircleView | null = null
  if (mine) {
    try {
      view = await call<CircleView>(`/circles/${preview.id}`)
    } catch (e) {
      catSays('Couldn’t load your answers.', sayError(e))
      return
    }
  }
  if (view) document.querySelector('.invite')?.replaceWith(inviteCard(view.circle, view.organizer))
  if (view?.me?.wish) shown(view.circle, view.me, view.organizer)
  else form(view?.circle ?? preview, view?.me ?? null, me.name ?? '', !!view?.organizer)
}

// ───────── the form ─────────

const WISHES = [
  'A really good book I haven’t read yet',
  'Something cozy for cold evenings',
  'Good coffee, I run on it',
  'A plant I can’t kill',
  'Anything handmade, I love that',
]
const LIKES = ['Books', 'Coffee', 'Tea', 'Plants', 'Chocolate', 'Stationery', 'Skincare', 'Games', 'Music', 'Art supplies', 'Socks', 'Snacks']
const DISLIKES = ['Candles', 'Mugs', 'Perfume', 'Sweets', 'Alcohol', 'Scented things', 'Clutter', 'Clothes']

/** Up to 3 short things: type and press Enter, or tap a suggestion. */
function chipsInput(name: string, label: string, start: string[], suggestions: string[]) {
  let items = [...start]
  const list = h('div', { class: 'chips' })
  const input = h('input', { class: 'input input--chip', id: `chips-${name}`, name, maxlength: 24, placeholder: 'Type and press Enter', autocomplete: 'off' })
  const sugg = h('div', { class: 'row quick' })
  const add = (raw: string) => {
    const v = raw.trim().replace(/\s+/g, ' ').slice(0, 24)
    if (!v || items.length >= 3 || items.some((x) => x.toLowerCase() === v.toLowerCase())) return
    items.push(v)
    paint()
  }
  const paint = () => {
    list.replaceChildren(...items.map((x) => h('button', {
      class: 'chip chip--on', type: 'button', 'aria-label': `Remove ${x}`,
      onclick: () => { items = items.filter((y) => y !== x); paint() },
    }, x, h('span', { 'aria-hidden': 'true' }, ' ×'))))
    input.hidden = items.length >= 3
    sugg.replaceChildren(...(items.length >= 3 ? [] : suggestions
      .filter((s) => !items.some((x) => x.toLowerCase() === s.toLowerCase())).slice(0, 6)
      .map((s) => h('button', { class: 'chip', type: 'button', onclick: () => add(s) }, `+ ${s}`))))
  }
  input.addEventListener('keydown', (e) => {
    if (e.key === 'Enter' || e.key === ',') {
      e.preventDefault()
      add(input.value)
      input.value = ''
    } else if (e.key === 'Backspace' && !input.value && items.length) {
      items.pop()
      paint()
    }
  })
  input.addEventListener('blur', () => {
    add(input.value)
    input.value = ''
  })
  paint()
  const el = h('div', { class: 'field' },
    h('label', { class: 'field__label', for: input.id }, label), list, input, sugg)
  return { el, get: () => items }
}

function form(c: CircleCard, me: Answers | null, myName: string, organizer: boolean) {
  const editing = !!me
  const lateJoin = !editing && c.status === 'drawn'
  catSays(editing ? 'What would make you smile?' : 'Welcome in!', editing
    ? `Your answers for “${c.name}”. Only your Secret Santa sees them.`
    : lateJoin
      ? 'Names are already drawn, but there’s room: join now and the sleigh slots you in, with a Secret Santa and a mission of your own.'
      : 'Tell your Secret Santa what you’d love. Only they see this.')

  const name = h('input', { class: 'input', name: 'display_name', maxlength: 40, autocomplete: 'given-name', value: me?.display_name ?? myName, required: true })
  const wish = h('textarea', { class: 'input textarea', id: 'wish', name: 'wish', maxlength: 280, rows: 3, placeholder: WISHES[Math.floor(Math.random() * WISHES.length)] })
  wish.value = me?.wish ?? ''
  const count = h('span', { class: 'count' })
  const paintCount = () => { count.textContent = `${wish.value.length}/280` }
  wish.addEventListener('input', paintCount)
  paintCount()

  const likes = chipsInput('likes', 'Yes please (up to 3)', me?.likes ?? [], LIKES)
  const dislikes = chipsInput('dislikes', 'No thanks (up to 3)', me?.dislikes ?? [], DISLIKES)
  const wishlist = h('input', { class: 'input', name: 'wishlist', type: 'url', inputmode: 'url', placeholder: 'amazon.in/hz/wishlist/…', value: me?.wishlist_url ?? '' })
  const linkedin = h('input', { class: 'input', name: 'linkedin', placeholder: 'linkedin.com/in/you', value: me?.linkedin ?? '', autocomplete: 'off' })
  const x = h('input', { class: 'input', name: 'x', placeholder: '@you', value: me?.x ? `@${me.x}` : '', autocomplete: 'off' })
  const insta = h('input', { class: 'input', name: 'instagram', placeholder: '@you', value: me?.instagram ? `@${me.instagram}` : '', autocomplete: 'off' })
  const socials = h('details', { class: 'more', open: !!(me?.linkedin || me?.x || me?.instagram) },
    h('summary', {}, 'Add your socials (optional)'),
    h('p', { class: 'hint' }, 'Your Santa can peek for gift ideas. Only people in this circle see these.'),
    field('LinkedIn', linkedin), field('X', x), field('Instagram', insta))

  const reveal = h('input', { type: 'checkbox', name: 'reveal_ok', checked: me?.reveal_ok === true })
  const revealRow = c.reveal === 'both_agree'
    ? h('label', { class: 'check' }, reveal, h('span', {},
        'On exchange day, it’s OK to show who we were to each other. ', h('span', { class: 'hint' }, 'Only happens if the other person says yes too.')))
    : null

  const msg = h('div', { 'aria-live': 'polite' })
  const save = h('button', { class: 'btn btn--block', type: 'submit' }, editing ? 'Save my answers' : 'Join the circle')
  const f = h('form', { class: 'stack', novalidate: true },
    field('Your name', name, 'Your Secret Santa sees it.'),
    h('div', { class: 'field' },
      h('label', { class: 'field__label', for: 'wish' }, 'Your wish ', count), wish,
      h('p', { class: 'hint' }, 'One thing, or a feeling. Your Santa sees this on their mission card.')),
    likes.el,
    dislikes.el,
    field('Wishlist link (optional)', wishlist, 'From Amazon, Flipkart, Myntra, Etsy, Nykaa or another big shop.'),
    socials,
    revealRow,
    msg,
    save,
  )
  f.addEventListener('submit', async (e) => {
    e.preventDefault()
    f.querySelector('.say--field')?.remove()
    if (!name.value.trim()) {
      msg.replaceChildren(h('p', { class: 'say', role: 'alert' }, 'Type a name so your Santa knows who you are.'))
      name.focus()
      return
    }
    save.setAttribute('disabled', '')
    save.textContent = 'Saving…'
    try {
      const r = await call<{ circle: CircleCard; me: Answers; joined: boolean }>(`/invite/${code}/join`, {
        body: {
          display_name: name.value, wish: wish.value, likes: likes.get(), dislikes: dislikes.get(),
          wishlist: wishlist.value, linkedin: linkedin.value, x: x.value, instagram: insta.value,
          reveal_ok: c.reveal === 'both_agree' ? reveal.checked : null,
        },
      })
      shown(r.circle, r.me, organizer, r.joined || !editing)
    } catch (err) {
      save.removeAttribute('disabled')
      save.textContent = editing ? 'Save my answers' : 'Join the circle'
      const e = err as ApiError
      const line = h('p', { class: 'say', role: 'alert' }, sayError(err))
      f.querySelector('.say--field')?.remove()
      msg.replaceChildren()
      const where: Record<string, HTMLElement> = {
        wish_has_link: wish, wish_has_contact: wish, unknown_shop: wishlist, bad_wishlist: wishlist,
        bad_linkedin: linkedin, bad_x: x, bad_instagram: insta, display_name_required: name, name_taken: name,
      }
      const field_ = e.code === 'please_rephrase' ? ({ wish, display_name: name } as Record<string, HTMLElement>)[String(e.extra.field)] : where[e.code]
      if (field_) {
        // Say it right under the box it's about.
        if (field_.closest('details')) (field_.closest('details') as HTMLDetailsElement).open = true
        line.classList.add('say--field')
        field_.closest('.field')!.append(line)
        field_.focus()
      } else {
        msg.replaceChildren(line)
      }
    }
  })
  next(f)
  toTop()
}

// ───────── after joining ─────────

function shown(c: CircleCard, me: Answers, organizer: boolean, justJoined = false) {
  const drawn = c.status !== 'open'
  document.querySelector('.invite')?.replaceWith(inviteCard(c, organizer))
  const revealed = c.status === 'revealed'
  catSays(revealed ? 'Exchange day has been! 🎁' : justJoined ? 'You’re in!' : 'You’re all set.', revealed
    ? 'The Santas are revealed. Open your missions to see who your Secret Santa was.'
    : drawn
      ? `Names have been drawn. Open your mission to see who you’re gifting.${me.wish ? '' : ' And write your wish: your Santa sees it the moment you save it.'}`
      : `On ${when(c.draw_at, c.timezone)}, Santa’s sleigh tells you who you’re gifting. Until then, you can change your answers.`)

  const copy = async () => {
    try {
      await navigator.clipboard.writeText(INSTALL_COMMAND)
      toast('Copied. Paste it in Terminal.')
    } catch {
      toast('Couldn’t copy. Select the line and copy it.')
    }
  }
  const leave = h('button', { class: 'btn btn--link', type: 'button' }, 'Leave this circle')
  leave.addEventListener('click', () => {
    leave.replaceWith(h('span', { class: 'confirm' }, 'Leave “', c.name, '”? ',
      h('button', {
        class: 'btn btn--link', type: 'button', onclick: async () => {
          try {
            await call(`/circles/${c.id}/leave`, { method: 'POST', body: {} })
            catSays('You left the circle.', drawn
              ? 'The sleigh re-routed your gifts, so nobody is left out. Open the invite link again to rejoin before the exchange.'
              : 'If that was a mistake, open the invite link again to rejoin.')
            next()
          } catch (e) {
            toast(sayError(e), 4000)
          }
        },
      }, 'Yes, leave'), ' · ',
      h('button', { class: 'btn btn--link', type: 'button', onclick: () => shown(c, me, organizer) }, 'Stay')))
  })

  next(
    h('div', { class: 'mine-card' },
      h('p', { class: 'mine-card__label' }, 'Your wish'),
      h('p', { class: 'mine-card__wish' }, me.wish ? `“${me.wish}”` : 'No wish yet'),
      me.likes.length || me.dislikes.length ? h('p', { class: 'tags' },
        ...me.likes.map((l) => h('span', { class: 'tag tag--yes' }, `✓ ${l}`)),
        ...me.dislikes.map((l) => h('span', { class: 'tag tag--no' }, `✗ ${l}`))) : null),
    h('div', { class: 'row' },
      drawn ? h('a', { class: 'btn', href: '/mission' }, revealed ? 'See who my Santa was' : 'Open my mission') : null,
      c.status === 'open' || c.status === 'drawn'
        ? h('button', { class: 'btn btn--paper', type: 'button', onclick: () => form(c, me, me.display_name, organizer) }, me.wish ? 'Edit my answers' : 'Write my wish')
        : null,
      calendarLink(c),
      organizer ? h('a', { class: 'btn btn--paper', href: `/manage/${c.id}` }, 'Manage circle') : null),
    h('h2', { class: 'sub' }, 'Get the sleigh on your Mac'),
    h('p', {}, 'Hearth is a tiny fireplace for your Mac. On draw day, Santa’s sleigh flies across your screen with your mission. Paste this in Terminal:'),
    h('div', { class: 'code-block' }, h('code', {}, INSTALL_COMMAND), h('button', { type: 'button', onclick: copy }, 'Copy')),
    h('p', { class: 'hint' }, 'No Mac? Your mission will be on this website too.'),
    organizer || revealed ? null : h('div', { class: 'row' }, leave),
  )
  toTop()
}

// ───────── go (last, so everything above is defined before the first await) ─────────

if (!/^[a-z]{3,10}-[a-z]{3,10}-[0-9]{4}$/.test(code)) {
  broken('This invite link looks broken.', 'Ask whoever sent it to copy the whole link again, or for a fresh one.')
} else {
  let preview: CircleCard | null = null
  try {
    preview = await api<CircleCard>(`/invite/${code}`)
  } catch (e) {
    if (e instanceof ApiError && e.code === 'invite_not_found') {
      broken('This invite link doesn’t work anymore.', 'The organizer may have made a new link. Ask them for the fresh one.')
    } else {
      broken('Couldn’t open this invite.', sayError(e))
    }
  }
  if (preview) await start(preview)
}

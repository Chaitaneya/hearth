// /fire: the Big Fire. One question at a time, then a last look at what strangers will see. Coming back shows how the wish
// is doing. Nobody else sees a wish until the server's checks have passed it.
import '../main'
import { ApiError, sayError } from '../lib/api'
import { call, field, myZone } from '../lib/circle'
import { catSays, next, signedIn, toTop } from '../lib/flow'
import { CITIES, countries, placeFrom, placeShown } from '../lib/places'
import { h, toast } from '../lib/ui'

interface Wish {
  id: string
  name: string
  place: string
  wish: string
  note: string | null
  status: 'pending' | 'ok' | 'held' | 'hidden'
  held_why: 'check' | 'report' | null
  held_code: string | null
  reached: number
}
interface Fire { paused: boolean; closed: boolean; held: boolean; by_the_fire: number; wish: Wish | null }

const WISH_MAX = 140, NOTE_MAX = 100
const BORN_BY = 2010        // 16 by the end of 2026

const { me } = await signedIn()

// ───────── the answers so far ─────────
/** A good first guess at the country, from the browser's time zone and language. */
function guessCountry(): string {
  if (/^Asia\/(Kolkata|Calcutta)$/.test(myZone())) return 'IN'
  const region = (() => { try { return new Intl.Locale(navigator.language).region } catch { return undefined } })()
  return region && countries().some((c) => c.code === region) ? region : ''
}
const firstName = (me.name ?? '').trim().split(/\s+/)[0]!.slice(0, 20)
const draft = { name: firstName, born: 0, country: guessCountry(), city: '', wish: '', note: '' }

// ───────── one question at a time ─────────
const STEPS = [askName, askPlace, askWish, review]
let at = 0

/** `problem`: something the server found in an earlier answer, said next to the question it's about. */
function go(i: number, problem?: string) {
  at = i
  STEPS[at]!()
  if (problem) document.querySelector('#next [aria-live]')!.replaceChildren(h('p', { class: 'say', role: 'alert' }, problem))
  toTop()
  document.querySelector<HTMLElement>('#next input, #next select, #next textarea, #next button')?.focus({ preventScroll: true })
}

/** A question's form: the controls, an error line, Next and Back. */
function step(controls: (Node | null)[], nextLabel: string, onNext: () => string | null | Promise<string | null>) {
  const n = STEPS.length - 1
  const pips = at < n ? h('p', { class: 'pips', 'aria-label': `Question ${at + 1} of ${n}` },
    ...Array.from({ length: n }, (_, i) => h('i', { class: i < at ? 'pip pip--done' : i === at ? 'pip pip--now' : 'pip' }))) : null
  const msg = h('div', { 'aria-live': 'polite' })
  const forward = h('button', { class: 'btn btn--block', type: 'submit' }, nextLabel)
  const back = at > 0 ? h('div', { class: 'row' }, h('button', { class: 'btn btn--link', type: 'button', onclick: () => go(at - 1) }, 'Back')) : null
  const form = h('form', { class: 'stack', novalidate: true }, ...controls, msg, forward, back)
  form.addEventListener('submit', async (e) => {
    e.preventDefault()
    forward.setAttribute('disabled', '')
    const problem = await onNext()
    forward.removeAttribute('disabled')
    if (problem) msg.replaceChildren(h('p', { class: 'say', role: 'alert' }, problem))
  })
  next(pips, form)
}

function askName() {
  catSays('What should a stranger call you?', 'A first name or a nickname. No last name needed.')
  const name = h('input', { class: 'input', name: 'name', maxlength: 20, value: draft.name, autocomplete: 'given-name' })
  const born = h('select', { class: 'input select', name: 'born' }, h('option', { value: '' }, 'Pick a year'))
  for (let y = 2026; y >= 1920; y--) born.append(h('option', { value: y, selected: y === draft.born }, String(y)))
  step([field('First name', name), field('Year you were born', born, 'The Big Fire is for people 16 and over. Hearth checks this and doesn’t keep it.')], 'Next', () => {
    draft.name = name.value.trim().replace(/\s+/g, ' ')
    draft.born = Number(born.value)
    if (!draft.name) return sayError(new ApiError(400, 'fire_name_required'))
    if (!draft.born) return sayError(new ApiError(400, 'fire_born_required'))
    if (draft.born > BORN_BY) return sayError(new ApiError(400, 'fire_too_young'))
    go(at + 1)
    return null
  })
}

function askPlace() {
  catSays('Where are you warming your paws?', 'Strangers see your city if it’s a big one. Otherwise they see your country.')
  const country = h('select', { class: 'input select', name: 'country' }, h('option', { value: '' }, 'Pick your country'))
  for (const c of countries()) country.append(h('option', { value: c.code, selected: c.code === draft.country }, c.name))
  const city = h('select', { class: 'input select', name: 'city' })
  const cityBox = field('City', city)
  const seen = h('p', { class: 'note' })
  const paintSeen = () => {
    const p = placeShown(country.value, city.value)
    seen.hidden = !p
    seen.textContent = `Strangers will see: ${p}`
  }
  const paintCities = () => {
    const list = CITIES[country.value] ?? []
    city.replaceChildren(h('option', { value: '' }, 'Just my country'), ...list.map((c) => h('option', { value: c, selected: c === draft.city }, c)))
    cityBox.hidden = !list.length
    paintSeen()
  }
  country.addEventListener('change', () => { draft.city = ''; paintCities() })
  city.addEventListener('change', paintSeen)
  paintCities()
  step([field('Country', country), cityBox, seen], 'Next', () => {
    draft.country = country.value
    draft.city = city.value
    if (!placeShown(draft.country, draft.city)) return sayError(new ApiError(400, 'fire_place_required'))
    go(at + 1)
    return null
  })
}

const IDEAS = ['one slow Sunday with nothing planned', 'to finally learn the guitar', 'for my grandmother to feel better', 'to see real snow', 'a year with more walks in it']

function counted(label: string, name: string, max: number, rows: number, value: string, placeholder: string) {
  const box = h('textarea', { class: 'input textarea', id: `f-${name}`, name, maxlength: max, rows, placeholder })
  box.value = value
  const count = h('span', { class: 'count' })
  const paint = () => { count.textContent = `${[...box.value].length}/${max}` }
  box.addEventListener('input', paint)
  paint()
  return { box, el: h('div', { class: 'field' }, h('label', { class: 'field__label', for: box.id }, label, ' ', count), box) }
}

function askWish() {
  catSays('What do you wish for?', 'Big or small. A stranger will find it under their tree.')
  const wish = counted('Your wish', 'wish', WISH_MAX, 3, draft.wish, IDEAS[Math.floor(Math.random() * IDEAS.length)]!)
  const note = counted('A little note for them (optional)', 'note', NOTE_MAX, 2, draft.note, 'Hope your fire stays warm tonight.')
  step([wish.el, note.el, h('p', { class: 'hint' }, 'No links, handles, emails or phone numbers.')], 'Next', () => {
    draft.wish = wish.box.value.replace(/\s+/g, ' ').trim()
    draft.note = note.box.value.replace(/\s+/g, ' ').trim()
    if (!draft.wish) return sayError(new ApiError(400, 'fire_wish_required'))
    go(at + 1)
    return null
  })
}

/** The wish the way a stranger gets it. */
function postcard(w: { name: string; place: string; wish: string; note: string | null }, tag = 'What a stranger sees') {
  return h('div', { class: 'mission mission--page is-shown' },
    h('span', { class: 'mission__tag' }, tag),
    h('p', { class: 'mission__wish' }, `“${w.wish}”`),
    w.note ? h('p', { class: 'mission__note' }, w.note) : null,
    h('p', { class: 'mission__lead' }, `${w.name} · ${w.place}`))
}

function review() {
  catSays('Ready for the sleigh?', 'This is everything a stranger will see.')
  const yes = h('input', { type: 'checkbox', name: 'consent' })
  step([
    postcard({ ...draft, place: placeShown(draft.country, draft.city)!, note: draft.note || null }),
    h('label', { class: 'check' }, yes, h('span', {}, 'Yes, strangers can read this. ',
      h('span', { class: 'hint' }, 'They can save a picture of the card, and a saved picture can’t be taken back. You can delete your wish any time, and Hearth deletes them all on 15 January.'))),
  ], 'Send it to the fire', async () => {
    if (!yes.checked) return sayError(new ApiError(400, 'fire_consent_required'))
    try {
      show(await call<Fire>('/fire', { body: { ...draft, note: draft.note || null, consent: true } }))
      return null
    } catch (e) {
      const about = e instanceof ApiError ? { name: 0, born: 0, place: 1, wish: 2, note: 2 }[String(e.extra.field)] : undefined
      if (about === undefined) return sayError(e)
      go(about, sayError(e))
      return null
    }
  })
}

// ───────── how it's doing ─────────
function edit(w: Wish) {
  Object.assign(draft, { name: w.name, wish: w.wish, note: w.note ?? '' }, placeFrom(w.place) ?? {})
  go(0)
}

async function remove(button: HTMLButtonElement) {
  if (button.dataset.sure !== 'yes') {                    // a second press, not a browser dialog
    button.dataset.sure = 'yes'
    button.textContent = 'Press again to delete it'
    return
  }
  button.setAttribute('disabled', '')
  try {
    const f = await call<Fire>('/fire', { method: 'DELETE' })
    toast('Your wish is gone.')
    show(f)
  } catch (e) {
    button.removeAttribute('disabled')
    toast(sayError(e))
  }
}

const macs = (n: number) => (n === 1 ? '1 Mac' : `${n.toLocaleString()} Macs`)

function show(f: Fire) {
  const w = f.wish
  if (f.closed) {
    catSays('The Big Fire is out for this year.', 'Every wish has been deleted, as promised. See you next December.')
    return next(h('a', { class: 'btn', href: '/' }, 'Back to the fire'))
  }
  if (!w) {
    if (f.held) {
      catSays('A person needs to look first.', 'Somebody reported your last wish. You can leave a new one once it’s been looked at.')
      return next()
    }
    if (f.paused) {
      catSays('The Big Fire is resting.', 'New wishes are paused for a little while. Come back later.')
      return next()
    }
    return go(0)
  }

  const reported = w.held_why === 'report'
  const hurting = w.status === 'held' && w.held_code === 'S11'
  if (w.status === 'ok') {
    catSays('Your wish is by the fire.', w.reached
      ? `The sleigh has carried it to ${macs(w.reached)} so far.`
      : 'It goes out with the next sleigh. Come back to see how far it travels.')
  } else if (w.status === 'pending') {
    catSays('The elves are reading your wish.', 'It goes out as soon as they’ve checked it. That’s usually a few minutes, or tomorrow if today is busy. You don’t need to keep this page open.')
  } else if (reported) {
    catSays('Your wish is on hold.', 'Somebody who got it reported it, so nobody can see it now. A person will take a look.')
  } else if (hurting) {
    catSays('This one stays between us.', 'The Big Fire can’t carry this wish. If you’re having a hard time, please talk to somebody today. You don’t have to do this alone.')
  } else {
    catSays('The fire can’t carry that one.', 'Strangers read these, so the check is strict, and sometimes it’s wrong. Try saying it another way.')
  }
  const del = h('button', { class: 'btn btn--link btn--danger', type: 'button', onclick: () => void remove(del) }, 'Delete my wish')
  next(
    hurting ? h('a', { class: 'btn btn--block', href: 'https://findahelpline.com', target: '_blank', rel: 'noopener' }, 'Find a free helpline near you') : null,
    hurting ? null : postcard(w, w.status === 'ok' ? undefined : w.status === 'pending' ? 'What a stranger will see' : 'Only you can see this'),
    w.status === 'ok' && f.by_the_fire > 1 ? h('p', { class: 'note' }, `${f.by_the_fire.toLocaleString()} wishes are by the fire right now.`) : null,
    h('div', { class: 'row row--after' },
      reported || f.paused ? null : h('button', { class: 'btn btn--paper', type: 'button', onclick: () => edit(w) }, w.status === 'held' ? 'Write another' : 'Change it'),
      del),
    w.status === 'ok' || w.status === 'pending'
      ? h('p', { class: 'quiet' }, 'Want strangers’ wishes under your own tree? ', h('a', { href: '/connect' }, 'Get Hearth for Mac'), '.') : null,
  )
  toTop()
}

catSays('Leave a wish by the Big Fire.', 'One moment…')
try {
  show(await call<Fire>('/fire'))
} catch (e) {
  catSays('The Big Fire didn’t answer.', sayError(e))
  next(h('button', { class: 'btn btn--paper', type: 'button', onclick: () => location.reload() }, 'Try again'))
}

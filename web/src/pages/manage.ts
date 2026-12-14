import '../main'
import { ApiError, sayError } from '../lib/api'
import {
  call, choice, CURRENCIES, field, inviteUrl, isoToZoned, money, shareBox, when, zonedToIso, zones,
  type CircleCard, type CircleView, type Person, type Settings,
} from '../lib/circle'
import { catSays, next, signedIn, toTop } from '../lib/flow'
import { h, toast } from '../lib/ui'

// /manage/<circle id>
const id = location.pathname.split('/')[2] ?? ''
await signedIn()

let view: CircleView
const loaded = await call<CircleView>(`/circles/${encodeURIComponent(id)}`).catch((e: unknown) => e)
if (loaded instanceof ApiError && loaded.status !== 404) {
  catSays('Couldn’t open this circle.', sayError(loaded))
} else if (loaded instanceof Error || !(loaded as CircleView).organizer) {
  catSays('This isn’t one of your circles.', 'Only the person who started a circle can manage it. Check you’re signed in with the same Google account.')
  next(h('p', {}, h('a', { class: 'btn btn--paper', href: '/start' }, 'Start a circle')))
} else {
  view = loaded as CircleView
  render()
}

async function reload() {
  view = await call<CircleView>(`/circles/${view.circle.id}`)
  render()
}

/** Ask once more, right where the button was. */
function confirmInline(button: HTMLElement, question: string, yes: string, act: () => Promise<void>) {
  const back = () => box.replaceWith(button)
  const go = h('button', { class: 'btn btn--link btn--danger', type: 'button' }, yes)
  go.addEventListener('click', async () => {
    go.setAttribute('disabled', '')
    try {
      await act()
    } catch (e) {
      toast(sayError(e), 4000)
      back()
    }
  })
  const box = h('span', { class: 'confirm' }, question, ' ', go, ' · ', h('button', { class: 'btn btn--link', type: 'button', onclick: back }, 'Cancel'))
  button.replaceWith(box)
  go.focus()
}

function render() {
  const { circle: c, invite_code: code, people = [] } = view
  const open = c.status === 'open'
  const waiting = people.filter((p) => !p.has_wish).length
  const revealed = c.status === 'revealed'
  catSays(c.name, open
    ? `${people.length === 1 ? 'Just you so far' : `${people.length} people`}. Santa’s sleigh draws names on ${when(c.draw_at, c.timezone)}.`
    : revealed
      ? 'The Santas are revealed! 🎉 Each person sees who their own Santa was. Still nobody (not even you) sees the whole list.'
      : 'Names have been drawn. Settings are locked now, and nobody (not even you) can see who has whom.')

  const meRow = people.find((p) => p.is_me)
  const sections: (Node | null)[] = [
    meRow && !meRow.has_wish && !revealed
      ? h('p', { class: 'say say--ok' }, 'You haven’t written your own wish yet. ', h('a', { href: `/join/${code}` }, 'Write it now'))
      : null,
  ]

  if (open) {
    const fresh = h('button', { class: 'btn btn--link', type: 'button' }, 'Make a new link')
    fresh.addEventListener('click', () => confirmInline(fresh, 'The old link stops working.', 'Make a new link', async () => {
      await call(`/circles/${c.id}/new-invite`, { method: 'POST', body: {} })
      toast('New link made. Share this one.')
      await reload()
    }))
    sections.push(h('h2', { class: 'sub' }, 'Invite link'), shareBox(c, code), h('div', { class: 'row' }, fresh))
  }

  // the draw
  const need = Math.max(0, view.min_people - people.length)
  if (open) {
    const light = h('button', { class: 'btn', type: 'button' }, 'Light the fire now')
    light.addEventListener('click', () => confirmInline(light, 'Draw names now? Anyone who joins later gets slotted in.', 'Yes, draw names', async () => {
      await call(`/circles/${c.id}/draw`, { body: {} })
      toast('Names are drawn! Everyone’s mission is waiting.')
      await reload()
    }))
    sections.push(
      h('h2', { class: 'sub' }, 'Drawing names'),
      need
        ? h('p', { class: 'note' }, `With ${c.gifts} gift${c.gifts > 1 ? 's' : ''} each, names can be drawn once ${view.min_people} people are in. ${need} more to go.`)
        : h('p', { class: 'note' }, `The sleigh draws names by itself on ${when(c.draw_at, c.timezone)}. Everyone who’s in by then is in the draw. Or light the fire early:`),
      view.draw_waiting === 'not_enough_people' && need
        ? h('p', { class: 'say' }, `The draw time has passed, but there aren’t enough people yet. It draws as soon as ${view.min_people} are in.`)
        : view.draw_waiting === 'draw_failed'
          ? h('p', { class: 'say' }, 'The sleigh had trouble drawing names. It tries again every few minutes, or you can light the fire below.')
          : null,
      need ? null : h('div', { class: 'row' }, light),
    )
  } else {
    const again = view.can_redraw ? h('button', { class: 'btn btn--link', type: 'button' }, 'Draw again') : null
    again?.addEventListener('click', () => confirmInline(again, 'Draw everyone’s names again?', 'Draw again', async () => {
      await call(`/circles/${c.id}/draw`, { body: { redraw: true } })
      toast('Drawn again.')
      await reload()
    }))
    sections.push(
      h('h2', { class: 'sub' }, 'Names are drawn'),
      h('p', { class: 'note' }, `${view.opened ?? 0} of ${people.length} ${people.length === 1 ? 'person has' : 'people have'} opened their mission.`),
      view.gifts_total
        ? h('p', { class: 'note' }, `${view.gifts_ready ?? 0} of ${view.gifts_total} gifts are ready.`,
            revealed ? null : h('span', { class: 'hint' }, ' Santas tick “I have their gift” on their mission. You never see whose.'))
        : null,
      revealed ? null : h('div', { class: 'row' }, h('a', { class: 'btn btn--paper', href: '/mission' }, 'See my mission'), again),
      again ? h('p', { class: 'hint' }, 'You can draw again until someone opens their mission.') : null,
    )
  }

  // the reveal
  const who = c.reveal === 'everyone' ? 'everyone finds out who their Santa was' : 'people find out who their Santa was, if both said yes'
  if (c.status === 'drawn') {
    const now = h('button', { class: 'btn btn--paper', type: 'button' }, 'Reveal now')
    now.addEventListener('click', () => confirmInline(now, 'Reveal everyone’s Santa now? This can’t be undone.', 'Yes, reveal', async () => {
      await call(`/circles/${c.id}/reveal`, { body: {} })
      toast(c.reveal === 'everyone' ? 'Revealed! 🎉 Everyone can see who their Santa was.' : 'Revealed! 🎉 Pairs who both said yes can see who their Santa was.', 3600)
      await reload()
    }))
    sections.push(
      h('h2', { class: 'sub' }, 'The reveal'),
      h('p', { class: 'note' }, `At the exchange (${when(c.exchange_at, c.timezone)}) ${who}. Swapped gifts early? Reveal now:`),
      h('div', { class: 'row' }, now),
    )
  } else if (revealed) {
    sections.push(
      h('h2', { class: 'sub' }, 'Santas revealed 🎉'),
      h('p', { class: 'note' }, `Revealed ${when(c.revealed_at ?? c.exchange_at, c.timezone)}. ` +
        (c.reveal === 'everyone' ? 'Everyone can see who their Santa was.' : 'Pairs who both said yes can see who their Santa was.')),
      h('div', { class: 'row' }, h('a', { class: 'btn btn--paper', href: '/mission' }, 'See who my Santa was')),
    )
  }

  // who's in
  const remind = waiting && (open || c.status === 'drawn')
    ? h('button', {
        class: 'btn btn--link', type: 'button',
        onclick: async () => {
          // before the draw the wish should be in by draw day; after it, Santas still see a wish written before the exchange
          const by = c.status === 'drawn' ? `before the exchange on ${when(c.exchange_at, c.timezone, false)}` : `before ${when(c.draw_at, c.timezone, false)}`
          const text = `🎅 Psst, Secret Santa “${c.name}”: if you haven’t yet, write your wish ${by}. ${inviteUrl(code)}`
          await navigator.clipboard.writeText(text).then(() => toast('Reminder copied. Paste it in your group chat.'), () => toast('Couldn’t copy.'))
        },
      }, 'Copy a reminder')
    : null
  sections.push(
    h('h2', { class: 'sub' }, `Who’s in (${people.length})`),
    waiting ? h('p', { class: 'hint' }, `${waiting} ${waiting === 1 ? 'person hasn’t' : 'people haven’t'} written a wish yet. `, remind) : null,
    h('ul', { class: 'people' }, ...people.map((p) => personRow(c, p, open || c.status === 'drawn'))),
    h('p', { class: 'hint' }, 'You see who joined and whether they wrote a wish. Never the wish itself, and never who has whom.'),
  )

  // details
  const change = open ? h('button', { class: 'btn btn--paper', type: 'button', onclick: () => settingsForm(c) }, 'Change details') : null
  sections.push(
    h('h2', { class: 'sub' }, 'Details'),
    h('dl', { class: 'sum' },
      row('Exchange', when(c.exchange_at, c.timezone)),
      row('Names drawn', when(c.drawn_at ?? c.draw_at, c.timezone)),
      row('Time zone', c.timezone.replace(/_/g, ' ')),
      row('Budget', money(c.budget_amount, c.budget_currency)),
      row('Gifts each', String(c.gifts)),
      row('Reveal', c.reveal === 'everyone' ? 'Everyone finds out' : 'Only if both say yes')),
    change ? h('div', { class: 'row' }, change) : null,
  )

  // delete
  const del = h('button', { class: 'btn btn--link', type: 'button' }, 'Delete this circle')
  del.addEventListener('click', () => confirmInline(del, `Delete “${c.name}” for everyone? This can’t be undone.`, 'Delete it', async () => {
    await call(`/circles/${c.id}`, { method: 'DELETE' })
    catSays('Circle deleted.', 'Everyone’s answers in it are gone too.')
    next(h('p', {}, h('a', { class: 'btn', href: '/start' }, 'Start a new circle')))
  }))
  sections.push(h('div', { class: 'row danger' }, del))

  next(...sections)
}

function row(label: string, value: string) {
  return h('div', { class: 'sum__row' }, h('dt', {}, label), h('dd', {}, value))
}

function personRow(c: CircleCard, p: Person, open: boolean) {
  let remove: HTMLButtonElement | null = null
  if (!p.is_me && open) {
    const b = h('button', { class: 'btn btn--link', type: 'button', 'aria-label': `Remove ${p.name}` }, 'Remove')
    const q = c.status === 'drawn' ? `Remove ${p.name}? The sleigh re-routes their gifts so nobody is left out.` : `Remove ${p.name}?`
    b.addEventListener('click', () => confirmInline(b, q, 'Remove', async () => {
      await call(`/circles/${c.id}/remove`, { body: { member: p.id } })
      toast(`${p.name} was removed.`)
      await reload()
    }))
    remove = b
  }
  return h('li', { class: 'person' },
    h('span', { class: 'person__name' }, p.name, p.is_me ? h('span', { class: 'person__you' }, ' (you)') : null),
    h('span', { class: p.has_wish ? 'person__wish person__wish--yes' : 'person__wish' }, p.has_wish ? '✓ wish written' : 'no wish yet'),
    remove)
}

// ───────── change details (before the draw) ─────────

function settingsForm(c: CircleCard) {
  catSays('Change details', 'Everyone sees the new details straight away.')
  const ex = isoToZoned(c.exchange_at, c.timezone)
  const dr = isoToZoned(c.draw_at, c.timezone)

  const name = h('input', { class: 'input', name: 'circle', maxlength: 60, value: c.name })
  const date = h('input', { class: 'input', type: 'date', value: ex.date, max: '2027-01-14' })
  const time = h('input', { class: 'input', type: 'time', value: ex.time, step: 900 })
  const zone = h('select', { class: 'input select' })
  for (const z of new Set([c.timezone, ...zones()])) zone.append(h('option', { value: z, selected: z === c.timezone }, z.replace(/_/g, ' ')))
  const drawDate = h('input', { class: 'input', type: 'date', value: dr.date })
  const drawTime = h('input', { class: 'input', type: 'time', value: dr.time, step: 900 })
  const amount = h('input', { class: 'input', type: 'number', inputmode: 'numeric', min: 0, step: 1, value: c.budget_amount ?? '', placeholder: 'No budget' })
  const currency = h('select', { class: 'input select' })
  const cur = c.budget_currency ?? CURRENCIES[0]!
  for (const x of new Set([cur, ...CURRENCIES])) currency.append(h('option', { value: x, selected: x === cur }, x))
  const gifts = choice('gifts', [1, 2, 3].map((n) => ({ value: n, label: String(n) })), c.gifts)
  const reveal = choice('reveal', [
    { value: 'everyone', label: 'Everyone finds out' },
    { value: 'both_agree', label: 'Only if both say yes' },
  ], c.reveal)

  const msg = h('div', { 'aria-live': 'polite' })
  const save = h('button', { class: 'btn btn--block', type: 'submit' }, 'Save changes')
  const f = h('form', { class: 'stack', novalidate: true },
    field('Circle name', name),
    h('div', { class: 'two' }, field('Exchange day', date), field('Time', time)),
    field('Time zone', zone),
    h('div', { class: 'two' }, field('Names drawn on', drawDate), field('At', drawTime)),
    h('div', { class: 'two two--wide' }, field('Budget per gift', amount, 'Leave empty for no budget.'), field('Currency', currency)),
    h('div', { class: 'field' }, h('span', { class: 'field__label' }, 'Gifts each'), gifts.el),
    h('div', { class: 'field' }, h('span', { class: 'field__label' }, 'Reveal on exchange day'), reveal.el),
    msg,
    save,
    h('div', { class: 'row' }, h('button', { class: 'btn btn--link', type: 'button', onclick: render }, 'Cancel')),
  )
  f.addEventListener('submit', async (e) => {
    e.preventDefault()
    const say = (t: string) => msg.replaceChildren(h('p', { class: 'say', role: 'alert' }, t))
    const tz = zone.value
    const exIso = zonedToIso(date.value, time.value, tz)
    const drIso = zonedToIso(drawDate.value, drawTime.value, tz)
    if (!name.value.trim()) return say('Give your circle a name.')
    if (!exIso || !drIso) return say('Pick a day and a time for both the exchange and the draw.')
    const raw = amount.value.trim()
    const n = raw ? Number(raw) : null
    if (n !== null && (!Number.isInteger(n) || n < 0)) return say('Type a whole number for the budget, or leave it empty.')
    if (n !== null && n > 10_000_000) return say('That’s a very big budget. Keep it under 10,000,000.')

    // Untouched dates go back exactly as they came, so the server keeps them (even close to the draw).
    const sameEx = Date.parse(exIso) === Date.parse(c.exchange_at)
    const sameDr = Date.parse(drIso) === Date.parse(c.draw_at)
    const body: Settings = {
      name: name.value, gifts: gifts.get(), timezone: tz,
      exchange_at: sameEx ? c.exchange_at : exIso,
      draw_at: sameDr ? (sameEx ? c.draw_at : null) : drIso,
      budget_amount: n, budget_currency: n === null ? null : currency.value,
      reveal: reveal.get() as Settings['reveal'],
    }
    save.setAttribute('disabled', '')
    try {
      await call(`/circles/${c.id}/settings`, { body })
      toast('Saved.')
      await reload()
    } catch (err) {
      save.removeAttribute('disabled')
      say(sayError(err))
    }
  })
  next(f)
  toTop()
  name.focus({ preventScroll: true })
}

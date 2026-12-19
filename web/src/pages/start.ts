import '../main'
import { sayError } from '../lib/api'
import {
  call, choice, CURRENCIES, field, guessCurrency, isoToZoned, money, myZone, shareBox, when, zonedToIso, zones,
  type CircleCard, type Settings,
} from '../lib/circle'
import { catSays, next, signedIn, toTop } from '../lib/flow'
import { h } from '../lib/ui'

const { me } = await signedIn()

// ───────── the answers so far ─────────
const HOUR = 3600e3
const SOONEST = 40 * HOUR   // the exchange is at least this far away: time to join, then a day to buy a gift
const SEASON_END = Date.parse('2027-01-15T00:00:00Z')

function firstGuess(): { date: string; time: string } {
  const zone = myZone()
  const now = Date.now()
  const today = isoToZoned(new Date(now).toISOString(), zone)
  const year = Number(today.date.slice(0, 4))
  // Christmas Eve evening if there's time (40 hours, plus a couple to fill this in); otherwise four days out.
  const eve = zonedToIso(`${year}-12-24`, '18:00', zone)
  if (eve && Date.parse(eve) > now + SOONEST + 2 * HOUR) return { date: `${year}-12-24`, time: '18:00' }
  return { date: isoToZoned(new Date(now + 4 * 24 * HOUR).toISOString(), zone).date, time: '18:00' }
}

const guess = firstGuess()
const draft = {
  name: '',
  date: guess.date,
  time: guess.time,
  zone: myZone(),
  drawDate: '',
  drawTime: '',
  customDraw: false,
  amount: null as number | null,
  currency: guessCurrency(),
  gifts: 1,
  reveal: 'everyone' as Settings['reveal'],
}

const exchangeIso = () => zonedToIso(draft.date, draft.time, draft.zone)
const customDrawIso = () => (draft.customDraw ? zonedToIso(draft.drawDate, draft.drawTime, draft.zone) : null)

/** Same rule as the database: 3 days before. If that's too close to now, 2 days before, but not sooner than 16 hours from now. */
function defaultDraw(exchange: string): string {
  const x = Date.parse(exchange)
  const three = x - 72 * HOUR
  return new Date(three >= Date.now() + 12 * HOUR ? three : Math.max(x - 48 * HOUR, Date.now() + 16 * HOUR)).toISOString()
}
const drawIso = () => customDrawIso() ?? (exchangeIso() ? defaultDraw(exchangeIso()!) : null)

/** The same checks the server makes, so the cat can say so straight away. */
function dateProblem(): string | null {
  const x = exchangeIso()
  if (!x) return 'Pick a day and a time for the gift exchange.'
  if (Date.parse(x) < Date.now() + SOONEST) return 'The exchange needs to be at least 40 hours away, so there’s time to join and to buy a gift.'
  if (Date.parse(x) > SEASON_END) return 'Hearth’s season ends on 15 January. Pick an exchange day before then.'
  if (draft.customDraw) {
    const d = customDrawIso()
    if (!d) return 'Pick a day and a time for drawing names.'
    if (Date.parse(d) > Date.parse(x) - 24 * HOUR) return 'Names need to be drawn at least a day before the exchange, so there’s time to shop.'
    if (Date.parse(d) < Date.now() + HOUR) return 'Names can be drawn from an hour from now. Pick a later time.'
  }
  return null
}

// ───────── one question at a time ─────────
const STEPS = [askName, askDate, askBudget, askGifts, askReveal, review]
let at = 0

function go(i: number) {
  at = Math.max(0, Math.min(STEPS.length - 1, i))
  STEPS[at]!()
  toTop()
  document.querySelector<HTMLElement>('#next input, #next select, #next button')?.focus({ preventScroll: true })
}

function pips() {
  const n = STEPS.length - 1
  if (at >= n) return null
  return h('p', { class: 'pips', 'aria-label': `Question ${at + 1} of ${n}` },
    ...Array.from({ length: n }, (_, i) => h('i', { class: i < at ? 'pip pip--done' : i === at ? 'pip pip--now' : 'pip' })))
}

/** A question's form: the controls, an error line, Next and Back. */
function step(controls: Node[], nextLabel: string, onNext: () => string | null | Promise<string | null>) {
  const msg = h('div', { 'aria-live': 'polite' })
  const go_ = h('button', { class: 'btn btn--block', type: 'submit' }, nextLabel)
  const back = at > 0 ? h('button', { class: 'btn btn--link', type: 'button', onclick: () => go(at - 1) }, 'Back') : null
  const form = h('form', { class: 'stack', novalidate: true }, ...controls, msg, go_, back ? h('div', { class: 'row' }, back) : null)
  form.addEventListener('submit', async (e) => {
    e.preventDefault()
    go_.setAttribute('disabled', '')
    const problem = await onNext()
    go_.removeAttribute('disabled')
    if (problem) msg.replaceChildren(h('p', { class: 'say', role: 'alert' }, problem))
  })
  next(pips(), form)
}

function askName() {
  catSays('What should we call this circle?', 'Everyone sees it when they open your link.')
  const input = h('input', { class: 'input', name: 'circle', maxlength: 60, placeholder: 'Design team', value: draft.name, autocomplete: 'off' })
  step([field('Circle name', input, 'Like “Design team”, “The Sharma cousins” or “Flat 4B”.')], 'Next', () => {
    draft.name = input.value.trim().replace(/\s+/g, ' ')
    if (!draft.name) return 'Give your circle a name first.'
    go(at + 1)
    return null
  })
  if (mine.length) {
    document.getElementById('next')!.append(h('p', { class: 'quiet mine' }, 'Your circles: ',
      ...mine.flatMap((c, i) => [i ? ' · ' : '', h('a', { href: `/manage/${c.id}` }, c.name)])))
  }
}

function askDate() {
  catSays('When do you swap gifts?', 'Pick the day of your party, call or office exchange.')
  const minDay = isoToZoned(new Date(Date.now() + SOONEST).toISOString(), draft.zone).date
  const date = h('input', { class: 'input', type: 'date', name: 'date', value: draft.date, min: minDay, max: '2027-01-14', required: true })
  const time = h('input', { class: 'input', type: 'time', name: 'time', value: draft.time, step: 900, required: true })
  const zone = h('select', { class: 'input select', name: 'zone' })
  for (const z of zones()) zone.append(h('option', { value: z, selected: z === draft.zone }, z.replace(/_/g, ' ')))

  const drawDate = h('input', { class: 'input', type: 'date', name: 'draw-date' })
  const drawTime = h('input', { class: 'input', type: 'time', name: 'draw-time', step: 900 })
  const drawBox = h('div', { class: 'two', hidden: !draft.customDraw },
    field('Draw names on', drawDate), field('At', drawTime))
  const drawLine = h('p', { class: 'note' })
  const toggle = h('button', { class: 'btn btn--link', type: 'button' })

  const read = () => {
    draft.date = date.value
    draft.time = time.value
    draft.zone = zone.value
    draft.drawDate = drawDate.value
    draft.drawTime = drawTime.value
  }
  const paint = () => {
    read()
    const d = drawIso()
    // an exchange too soon has no usual draw time: say nothing (the error says what's wrong)
    const x = exchangeIso()
    drawLine.textContent = d && x && !draft.customDraw && Date.parse(x) >= Date.now() + SOONEST
      ? `Santa’s sleigh draws names on ${when(d, draft.zone)}. Everyone joins before then.`
      : ''
    drawLine.hidden = !drawLine.textContent
    toggle.textContent = draft.customDraw ? 'Use the usual time (3 days before)' : 'Draw names at a different time'
  }
  toggle.addEventListener('click', () => {
    read()
    draft.customDraw = !draft.customDraw
    if (draft.customDraw && !draft.drawDate) {
      const d = isoToZoned(drawIso() ?? new Date().toISOString(), draft.zone)
      drawDate.value = d.date
      drawTime.value = d.time
    }
    drawBox.hidden = !draft.customDraw
    paint()
  })
  if (draft.customDraw) {
    drawDate.value = draft.drawDate
    drawTime.value = draft.drawTime
  }
  for (const el of [date, time, zone, drawDate, drawTime]) el.addEventListener('input', paint)
  paint()

  step([
    h('div', { class: 'two' }, field('Exchange day', date), field('Time', time)),
    field('Time zone', zone),
    drawLine,
    drawBox,
    h('div', { class: 'row' }, toggle),
  ], 'Next', () => {
    read()
    const problem = dateProblem()
    if (problem) return problem
    go(at + 1)
    return null
  })
}

const QUICK: Record<string, number[]> = {
  INR: [500, 1000, 2000], USD: [20, 30, 50], EUR: [20, 30, 50], GBP: [15, 25, 40], CAD: [25, 40, 60], AUD: [25, 40, 60],
  SGD: [25, 40, 60], AED: [75, 100, 200], JPY: [2000, 3000, 5000],
}

function askBudget() {
  catSays('Is there a budget?', 'Everyone sees it, so nobody overspends or feels short.')
  const amount = h('input', { class: 'input', type: 'number', inputmode: 'numeric', min: 0, max: 10000000, step: 1, name: 'amount', placeholder: '1000', value: draft.amount ?? '' })
  const currency = h('select', { class: 'input select', name: 'currency' })
  for (const c of new Set([draft.currency, ...CURRENCIES])) currency.append(h('option', { value: c, selected: c === draft.currency }, c))
  const quick = h('div', { class: 'row quick' })
  const paintQuick = () => {
    quick.replaceChildren(...(QUICK[currency.value] ?? []).map((n) =>
      h('button', { class: 'chip', type: 'button', onclick: () => { amount.value = String(n) } }, money(n, currency.value))))
  }
  currency.addEventListener('change', paintQuick)
  paintQuick()

  const read = (): string | null => {
    draft.currency = currency.value
    const raw = amount.value.trim()
    if (!raw) { draft.amount = null; return null }
    const n = Number(raw)
    if (!Number.isInteger(n) || n < 0) return 'Type a whole number for the budget, or pick “No budget”.'
    if (n > 10_000_000) return 'That’s a very big budget. Keep it under 10,000,000.'
    draft.amount = n
    return null
  }
  step([
    h('div', { class: 'two two--wide' }, field('Budget per gift', amount), field('Currency', currency)),
    quick,
    h('div', { class: 'row' }, h('button', {
      class: 'btn btn--link', type: 'button',
      onclick: () => { draft.amount = null; go(at + 1) },
    }, 'No budget')),
  ], 'Next', () => {
    const problem = read()
    if (problem) return problem
    go(at + 1)
    return null
  })
}

function askGifts() {
  catSays('How many gifts does each person give?', 'Most circles pick one. Small teams sometimes like two or three.')
  const pick = choice('gifts', [
    { value: 1, label: 'One', hint: 'Everyone gives one gift and gets one. Needs 3 or more people.' },
    { value: 2, label: 'Two', hint: 'Two Secret Santas each, two gifts to buy. Needs 5 or more.' },
    { value: 3, label: 'Three', hint: 'Three each. For close groups of 7 or more.' },
  ], draft.gifts)
  step([pick.el], 'Next', () => {
    draft.gifts = pick.get()
    go(at + 1)
    return null
  })
}

function askReveal() {
  catSays('On exchange day, who finds out who their Santa was?', 'Some circles love the big reveal. Some like the mystery.')
  const pick = choice('reveal', [
    { value: 'everyone', label: 'Everyone', hint: 'On exchange day, everyone sees who their Santa was.' },
    { value: 'both_agree', label: 'Only if both say yes', hint: 'You and your Santa each choose. Both yes, and you both find out.' },
  ], draft.reveal)
  step([pick.el], 'Next', () => {
    draft.reveal = pick.get() as Settings['reveal']
    go(at + 1)
    return null
  })
}

function review() {
  catSays('All good?', 'Check it over. You can change anything until the sleigh draws names.')
  const x = exchangeIso()!
  const d = drawIso()!
  const row = (label: string, value: string, i: number) => h('div', { class: 'sum__row' },
    h('dt', {}, label), h('dd', {}, value),
    h('button', { class: 'btn btn--link', type: 'button', onclick: () => go(i), 'aria-label': `Change ${label.toLowerCase()}` }, 'Change'))
  const list = h('dl', { class: 'sum' },
    row('Circle', draft.name, 0),
    row('Exchange', when(x, draft.zone), 1),
    row('Names drawn', when(d, draft.zone), 1),
    row('Budget', money(draft.amount, draft.amount === null ? null : draft.currency), 2),
    row('Gifts each', String(draft.gifts), 3),
    row('Reveal', draft.reveal === 'everyone' ? 'Everyone finds out' : 'Only if both say yes', 4),
  )
  step([list], 'Start the circle', async () => {
    const problem = dateProblem()
    if (problem) return problem
    const body: Settings = {
      name: draft.name, gifts: draft.gifts, exchange_at: x, timezone: draft.zone, draw_at: customDrawIso(),
      budget_amount: draft.amount, budget_currency: draft.amount === null ? null : draft.currency, reveal: draft.reveal,
    }
    try {
      const made = await call<CircleCard & { invite_code: string }>('/circles', { body })
      done(made, made.invite_code)
      return null
    } catch (e) {
      return sayError(e)
    }
  })
}

function done(c: CircleCard, code: string) {
  catSays('Your circle is ready.', `Send this link to everyone in “${c.name}”. They join with a wish before ${when(c.draw_at, c.timezone)}, when Santa’s sleigh draws names.`)
  next(
    shareBox(c, code),
    h('p', { class: 'note' }, 'You’re in the circle too. Write your own wish next, so your Secret Santa knows what you’d love.'),
    h('div', { class: 'stack' },
      h('a', { class: 'btn btn--block', href: `/join/${code}` }, 'Write my wish'),
      h('a', { class: 'btn btn--paper btn--block', href: `/manage/${c.id}` }, 'See who’s joined')),
  )
  toTop()
}

const mine = me.circles.filter((c) => c.organizer && c.status !== 'closed')
go(0)

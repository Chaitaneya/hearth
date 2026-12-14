// Notes from your Secret Santa on /mission: the letter you write to your giftee (with "I have their gift"), and the
// notes you've received, which arrive as sealed envelopes and open into letters with a North Pole postmark.
import { sayError } from './api'
import { call, when, type CircleCard } from './circle'
import { h, toast } from './ui'

export const NOTE_MAX = 150

export interface Note { id: string; loop: number; body: string; at: string }
export interface NoteToday { body: string; deliver_at: string }

// ───────── pixel art, drawn from character grids (like the Mac app's sprites) ─────────

const INK = '#3b2a20'
const PAL: Record<string, string> = {
  K: INK, P: '#f6e8d0', L: '#fffaf0', E: '#c9a77e', B: '#e9d6b5', W: '#fffdf7', k: '#b9a58e',
  R: '#a8242a', r: '#e5383b', S: '#fffdf7', F: '#e5383b', b: '#eef3ff', G: '#3fa05a', g: '#2e7d46', Y: '#ffd84a', T: '#7a4a2c',
}

/** Rows of palette letters → a crisp SVG (one rect per run of the same colour). */
function pixels(rows: string[], cls: string): string {
  const w = Math.max(...rows.map((r) => r.length))
  let rects = ''
  rows.forEach((row, y) => {
    for (let x = 0; x < row.length;) {
      const c = row.charAt(x)
      let n = 1
      while (row[x + n] === c) n++
      if (PAL[c]) rects += `<rect x="${x}" y="${y}" width="${n}" height="1" fill="${PAL[c]}"/>`
      x += n
    }
  })
  return `<svg class="${cls}" viewBox="0 0 ${w} ${rows.length}" shape-rendering="crispEdges" aria-hidden="true">${rects}</svg>`
}

const BLANK = '................'
// a sealed envelope (the top six rows stay empty so it doesn't jump when it opens)
const ENVELOPE = [
  BLANK, BLANK, BLANK, BLANK, BLANK, BLANK,
  '.KKKKKKKKKKKKKK.',
  'KELLLLLLLLLLLLEK',
  'KPELLLLLLLLLLEPK',
  'KPPELLLLLLLLEPPK',
  'KPPPELLLLLLEPPPK',
  'KPPPPELLLLEPPPPK',
  'KPPPPPERREPPPPPK',
  'KPPPPPRrRRPPPPPK',
  'KPPPPPRRRRPPPPPK',
  'KPPPPPPRRPPPPPPK',
  'KPPPPPPPPPPPPPPK',
  '.KKKKKKKKKKKKKK.',
]
// …and opened: the flap up, the letter rising out of the pocket
const ENVELOPE_OPEN = [
  '.......KK.......',
  '......KLLK......',
  '...KKKKKKKKKK...',
  '...KWWWWWWWWK...',
  '..KKWkkkkkkWKK..',
  '.KLKWWWWWWWWKLK.',
  'KLLKWkkkkkWWKLLK',
  'KBBKWWWWWWWWKBBK',
  'KPKKWkkkkWWWKKPK',
  'KPPPKWWWWWWKPPPK',
  'KPPPPKKKKKKPPPPK',
  'KPPPPPPPPPPPPPPK',
  'KPPPPPPPPPPPPPPK',
  'KPPPPPPPPPPPPPPK',
  'KPPPPPPPPPPPPPPK',
  'KPPPPPPPPPPPPPPK',
  'KPPPPPPPPPPPPPPK',
  '.KKKKKKKKKKKKKK.',
]
// a postage stamp: perforated edge, a little tree
const STAMP = [
  'S.S.S.S.S.S.S',
  '.SSSSSSSSSSS.',
  'SSFFFFFFFFFSS',
  '.SFbbbYbbbFS.',
  'SSFbbGGGbbFSS',
  '.SFbGGgGGbFS.',
  'SSFbbGGGbbFSS',
  '.SFbGGGgGbFS.',
  'SSFGGgGGGGFSS',
  '.SFbbbTbbbFS.',
  'SSFbbbTbbbFSS',
  '.SFFFFFFFFFS.',
  'SSSSSSSSSSSSS',
  'S.S.S.S.S.S.S',
]

function svg(markup: string): HTMLElement {
  const box = h('span', { class: 'px-art', 'aria-hidden': 'true' })
  box.innerHTML = markup   // our own drawings only: never anything people typed
  return box
}
const envelope = () => svg(pixels(ENVELOPE, 'env env--shut') + pixels(ENVELOPE_OPEN, 'env env--open'))
const stamp = () => svg(pixels(STAMP, 'stamp'))

/** The North Pole postmark: two rings, the words around them, the day and hour it arrived in the middle. */
function postmark(n: Note, zone: string): HTMLElement {
  const d = new Date(n.at)
  const day = new Intl.DateTimeFormat('en-GB', { day: 'numeric', month: 'short', timeZone: zone }).format(d).toUpperCase()
  const hour = new Intl.DateTimeFormat('en-US', { hour: 'numeric', timeZone: zone }).format(d).replace(/\s/g, ' ')
  const id = `pm-${n.id.replace(/[^a-z0-9]/gi, '')}`
  return svg(`<svg class="postmark" viewBox="0 0 100 100" aria-hidden="true">
    <circle cx="50" cy="50" r="45" fill="none" stroke="currentColor" stroke-width="2.6"/>
    <circle cx="50" cy="50" r="31" fill="none" stroke="currentColor" stroke-width="1.6"/>
    <path id="${id}" fill="none" d="M50,50 m-35,0 a35,35 0 1,1 70,0 a35,35 0 1,1 -70,0"/>
    <text class="postmark__ring"><textPath href="#${id}" textLength="214" lengthAdjust="spacing">NORTH POLE ✶ SLEIGH POST ✶ HEARTH ✶</textPath></text>
    <text class="postmark__day" x="50" y="53" text-anchor="middle">${day}</text>
    <text class="postmark__hour" x="50" y="66" text-anchor="middle">${hour}</text>
  </svg>`)
}

/** Ask once more, in place of the button. */
function ask(button: HTMLElement, question: string, yes: string, act: () => Promise<void>) {
  const back = () => box.replaceWith(button)
  const go = h('button', { class: 'btn btn--link btn--danger', type: 'button' }, yes)
  go.addEventListener('click', async () => {
    go.setAttribute('disabled', '')
    try { await act() } catch (e) { toast(sayError(e), 4000); back() }
  })
  const box = h('span', { class: 'confirm' }, question, ' ', go, ' · ', h('button', { class: 'btn btn--link', type: 'button', onclick: back }, 'Cancel'))
  button.replaceWith(box)
  go.focus()
}

// ───────── the Santa's side: "I have their gift" and today's note ─────────

export interface DeskMission { loop: number; giftee: { name: string }; gift_ready: boolean; notes_off: boolean; note_today: NoteToday | null }

/** Under an opened mission: tick when the gift is bought, and write today's note. */
export function desk(c: CircleCard, m: DeskMission): HTMLElement {
  const box = h('div', { class: 'desk' })
  const tick = h('input', { type: 'checkbox', checked: m.gift_ready })
  tick.addEventListener('change', async () => {
    const want = tick.checked
    try {
      await call(`/missions/${c.id}/ready`, { body: { loop: m.loop, ready: want } })
      m.gift_ready = want
    } catch (e) {
      tick.checked = !want
      toast(sayError(e), 4000)
    }
  })
  box.append(h('label', { class: 'ready' }, tick, h('span', { class: 'ready__box', 'aria-hidden': 'true' }), `I have ${m.giftee.name}’s gift`))

  if (m.notes_off) {
    box.append(h('p', { class: 'note' }, `${m.giftee.name} turned off notes. Your gift still says it all.`))
    return box
  }
  let letter = m.note_today ? sent(c, m, () => { const w = writer(c, m); letter.replaceWith(w); letter = w }) : writer(c, m)
  box.append(letter)

  function writer(c: CircleCard, m: DeskMission): HTMLElement {
    const pad = h('textarea', {
      class: 'letter__pad', rows: 3, maxlength: NOTE_MAX, 'aria-label': `Your note to ${m.giftee.name}`,
      placeholder: 'Say something kind, drop a hint, or tell a terrible joke.',
    })
    pad.value = m.note_today?.body ?? ''
    const left = h('span', { class: 'letter__left' })
    const count = () => {
      const n = NOTE_MAX - pad.value.length
      left.textContent = `${n} left`
      left.classList.toggle('is-low', n <= 15)
    }
    pad.addEventListener('input', count)
    count()
    const send = h('button', { class: 'btn', type: 'submit' }, 'Send by sleigh')
    const form = h('form', { class: 'letter letter--write', novalidate: true },
      stamp(),
      h('p', { class: 'letter__to' }, 'To ', h('b', {}, m.giftee.name)),
      pad,
      h('div', { class: 'letter__bar' }, left, send),
    )
    form.addEventListener('submit', async (ev) => {
      ev.preventDefault()
      if (!pad.value.trim()) { pad.focus(); return }
      send.setAttribute('disabled', '')
      try {
        m.note_today = await call<NoteToday>(`/missions/${c.id}/note`, { body: { loop: m.loop, body: pad.value } })
        const s = sent(c, m, () => { const w = writer(c, m); s.replaceWith(w); letter = w; (w.querySelector('textarea') as HTMLTextAreaElement).focus() })
        s.classList.add('mission--pop')
        wrap.replaceWith(s)
        letter = s
      } catch (e) {
        send.removeAttribute('disabled')
        toast(sayError(e), 4500)
      }
    })
    const wrap = h('div', {}, form, h('p', { class: 'hint letter__hint' }, 'One note a day. It arrives tomorrow morning, and it never says it’s from you.'))
    return wrap
  }
  return box
}

/** Today's note, waiting in the sleigh. */
function sent(c: CircleCard, m: DeskMission, change: () => void): HTMLElement {
  const t = m.note_today!
  return h('div', { class: 'letter letter--sent' },
    stamp(),
    h('p', { class: 'letter__to' }, 'To ', h('b', {}, m.giftee.name)),
    h('p', { class: 'letter__body' }, t.body),
    h('div', { class: 'letter__bar' },
      h('span', { class: 'letter__status' }, `In the sleigh · arrives ${when(t.deliver_at, c.timezone)}`),
      h('button', { class: 'btn btn--link', type: 'button', onclick: change }, 'Change it')),
  )
}

// ───────── the giftee's side: notes that came by sleigh ─────────

export interface Mailbox {
  circle: CircleCard
  notes: Note[]
  muted_loops: number[]
  santas?: { loop: number; name?: string }[]
}

const SEEN = 'hearth.notes.seen'
function seenSet(): Set<string> { try { return new Set(JSON.parse(localStorage.getItem(SEEN) ?? '[]')) } catch { return new Set() } }
function markSeen(ids: string[]) {
  const s = seenSet()
  ids.forEach((i) => s.add(i))
  try { localStorage.setItem(SEEN, JSON.stringify([...s].slice(-400))) } catch { /* private mode: they stay sealed */ }
}

/** Unopened notes, for the page's opening line. */
export const unseenNotes = (b: Mailbox) => { const s = seenSet(); return b.notes.filter((n) => !s.has(n.id)).length }

/** Who signs a note: "your Secret Santa", or once revealed, their name. With 2–3 Santas, which one. */
function signature(b: Mailbox, loop: number): string {
  const name = b.santas?.find((s) => s.loop === loop)?.name
  if (name) return `— ${name}, your Secret Santa`
  return b.circle.gifts > 1 ? `— Secret Santa #${loop}` : '— your Secret Santa'
}

function letter(b: Mailbox, n: Note, rerender: () => void): HTMLElement {
  const off = h('button', { class: 'btn btn--link', type: 'button' }, 'Turn off notes from this Santa')
  off.addEventListener('click', () => ask(off, 'Turn off their notes? They’ll see notes are off, and on exchange day they stay a mystery.', 'Turn off', async () => {
    await call(`/missions/${b.circle.id}/mute`, { body: { loop: n.loop, muted: true } })
    b.muted_loops = [...b.muted_loops, n.loop]
    b.notes = b.notes.filter((x) => x.loop !== n.loop)
    rerender()
  }))
  const report = h('button', { class: 'btn btn--link', type: 'button' }, 'Report')
  report.addEventListener('click', () => ask(report, 'Report this note? It’s hidden straight away.', 'Report', async () => {
    await call(`/notes/${n.id}/report`, { body: {} })
    b.notes = b.notes.filter((x) => x.id !== n.id)
    toast('Reported. The note is hidden.')
    rerender()
  }))
  const open = b.circle.status === 'drawn'
  return h('article', { class: 'letter letter--got' },
    postmark(n, b.circle.timezone),
    h('p', { class: 'letter__body' }, n.body),
    h('p', { class: 'letter__sign' }, signature(b, n.loop)),
    open ? h('p', { class: 'letter__foot' }, off, ' · ', report) : null,
  )
}

/** "From your Secret Santa": sealed envelopes for new notes, letters for the rest, and notes you turned off. */
export function mailbox(b: Mailbox): HTMLElement {
  const box = h('section', { class: 'mailbox', 'aria-label': 'Notes from your Secret Santa' })
  const rerender = () => { const n = mailbox(b); box.replaceWith(n) }
  const seen = seenSet()
  const fresh = b.notes.filter((n) => !seen.has(n.id))
  const read = b.notes.filter((n) => seen.has(n.id))
  const open = b.circle.status === 'drawn'

  if (!b.notes.length && !open) return box   // after the exchange with no notes there's nothing to say (not even "off")
  box.append(h('h3', { class: 'mailbox__head' }, 'From your Secret Santa'))

  if (fresh.length) {
    const art = envelope()
    const btn = h('button', { class: 'gift-btn gift-btn--mail', type: 'button' },
      art,
      h('span', {}, fresh.length > 1 ? `${fresh.length} notes came by sleigh` : 'A note came by sleigh',
        h('span', { class: 'gift-btn__sub' }, 'Open it')))
    btn.addEventListener('click', () => {
      btn.setAttribute('disabled', '')
      art.classList.add('is-open')
      const reveal = () => {
        markSeen(fresh.map((n) => n.id))
        const letters = fresh.map((n) => { const l = letter(b, n, rerender); l.classList.add('mission--pop'); return l })
        btn.replaceWith(...letters)
      }
      if (matchMedia('(prefers-reduced-motion: reduce)').matches) reveal()
      else setTimeout(reveal, 520)
    })
    box.append(btn)
  }

  const shown = read.slice(0, 3), older = read.slice(3)
  shown.forEach((n) => box.append(letter(b, n, rerender)))
  if (older.length) {
    const more = h('details', { class: 'more' }, h('summary', {}, `${older.length} older ${older.length === 1 ? 'note' : 'notes'}`))
    older.forEach((n) => more.append(letter(b, n, rerender)))
    box.append(more)
  }

  if (!b.notes.length && !b.muted_loops.length) {
    box.append(h('p', { class: 'note' }, 'If your Secret Santa writes to you, their notes arrive here in the morning.'))
  }
  for (const loop of open ? b.muted_loops : []) {   // after the exchange there's nothing to turn back on
    const on = h('button', { class: 'btn btn--link', type: 'button' }, 'Turn them back on')
    on.addEventListener('click', async () => {
      on.setAttribute('disabled', '')
      try {
        await call(`/missions/${b.circle.id}/mute`, { body: { loop, muted: false } })
        location.reload()   // their notes come back in order
      } catch (e) { on.removeAttribute('disabled'); toast(sayError(e), 4000) }
    })
    box.append(h('p', { class: 'note' }, `Notes from ${b.circle.gifts > 1 ? `Secret Santa #${loop}` : 'your Secret Santa'} are off. `, on))
  }
  return box
}

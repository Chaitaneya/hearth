// A Christmas note from Chaitanya to everyone whose Mac is connected. From 6 PM on Christmas Eve, where the Mac is, it
// rides along with the Mac's sync as one more envelope, so Hearth 1.3 and later show it without an update. Each Mac
// remembers the note's id and brings it once. It stays in the sync until the season ends: an envelope somebody opens
// days later still needs its words.
//
// Hearth reads it as a note in a circle of its own:
//   • the circle isn't in `circles`, so it never shows up in the Mac's menu
//   • two gifts and Santa number 0 make the card say "Secret Santa #0", so nobody takes it for their own Santa's note
//   • "closed" keeps "Turn off notes from this Santa" off the card

export const CHRISTMAS_NOTE = `Merry Christmas! 🎄
I’m Chaitanya. I made Hearth, grumpy cat included.
Thank you for giving it a corner of your screen this December. You made a small project feel like a big deal.
I hope your Christmas is warm, wherever you are.
Now close this laptop. The cat will watch the fire.`

const HOME = 'Asia/Kolkata'

/** 6 PM on 24 December 2026 in a time zone. Throws on a zone that doesn't exist. */
function sixOnChristmasEve(zone: string): Date {
  const wall = Date.UTC(2026, 11, 24, 18)
  const there = new Intl.DateTimeFormat('en-US', {
    timeZone: zone, hourCycle: 'h23', year: 'numeric', month: 'numeric', day: 'numeric', hour: 'numeric', minute: 'numeric',
  }).formatToParts(wall)
  const n = (type: string) => Number(there.find((p) => p.type === type)?.value)
  const offset = Date.UTC(n('year'), n('month') - 1, n('day'), n('hour'), n('minute')) - wall
  return new Date(wall - offset)
}

interface Sync { at: string; circles: { timezone: string }[]; missions: unknown[] }

/** The Mac's sync, with the note added once it's time. `zone`: where the Mac is, if we know. */
export function withChristmasNote<T extends Sync>(sync: T, zone?: string | null): T {
  let tz = zone || sync.circles[0]?.timezone || HOME
  let from: Date
  try {
    from = sixOnChristmasEve(tz)
  } catch {
    from = sixOnChristmasEve(tz = HOME)
  }
  if (new Date(sync.at) < from) return sync
  const at = from.toISOString().replace('.000Z', '+00:00')      // written like the database's own times
  return {
    ...sync,
    missions: [...sync.missions, {
      circle: {
        id: 'christmas-2026', name: 'Chaitanya', status: 'closed', gifts: 2, timezone: tz,
        draw_at: at, exchange_at: at, drawn_at: null, revealed_at: null, budget_amount: null, budget_currency: null,
      },
      missions: [],
      notes: [{ id: 'christmas-2026', loop: 0, body: CHRISTMAS_NOTE, at }],
      muted_loops: [],
    }],
  }
}

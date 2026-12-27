// The one API door: same address as the site, under /api.

export class ApiError extends Error {
  constructor(readonly status: number, readonly code: string, readonly extra: Record<string, unknown> = {}) {
    super(code)
  }
}

export interface MyCircle {
  id: string
  name: string
  organizer: boolean
  status: 'open' | 'drawn' | 'revealed' | 'closed'
  gifts: number
  draw_at: string
  exchange_at: string
  timezone: string
}

export interface Me {
  id: string
  name: string | null
  email: string
  blocked: boolean
  circles: MyCircle[]
  bigfire: boolean
}

export async function api<T>(path: string, init: { method?: string; body?: unknown; token?: string | null } = {}): Promise<T> {
  const headers: Record<string, string> = { accept: 'application/json' }
  if (init.token) headers.authorization = `Bearer ${init.token}`
  if (init.body !== undefined) headers['content-type'] = 'application/json'

  let res: Response
  try {
    res = await fetch(`/api${path}`, {
      method: init.method ?? (init.body === undefined ? 'GET' : 'POST'),
      headers,
      body: init.body === undefined ? undefined : JSON.stringify(init.body),
    })
  } catch {
    throw new ApiError(0, 'offline')
  }
  const data = (await res.json().catch(() => ({}))) as Record<string, unknown>
  if (!res.ok) {
    const { error, ...extra } = data
    throw new ApiError(res.status, typeof error === 'string' ? error : 'unknown', extra)
  }
  return data as T
}

/** What the cat says when something goes wrong. Says what happened and what to do. */
export function sayError(e: unknown): string {
  const code = e instanceof ApiError ? e.code : 'unknown'
  switch (code) {
    case 'offline': return 'Can’t reach Hearth. Check your connection and try again.'
    case 'signed_out': return 'You were signed out. Sign in again to continue.'
    case 'name_required': return 'Type a name so people know who you are.'
    case 'too_long': return `That’s a little long. Keep it under ${(e as ApiError).extra.max ?? 'the limit'} characters.`
    case 'not_set_up': return 'Hearth’s server isn’t connected to its database yet.'
    case 'db_unavailable': return 'Hearth is having trouble saving right now. Try again in a minute.'
    case 'slow_down': return 'That’s a lot at once. Wait a few minutes, then try again.'
    case 'paused': return 'New circles and joins are paused for a little while. Try again later.'
    case 'blocked': return 'This account can’t use Hearth.'
    case 'no_profile': return 'Sign in again to continue.'
    case 'try_again': return 'That didn’t go through. Try again.'
    // starting and changing a circle
    case 'too_many_circles': return 'You already have 5 circles going. Delete one first.'
    case 'bad_gifts': return 'Pick 1, 2 or 3 gifts each.'
    case 'bad_timezone': return 'Pick a time zone from the list.'
    case 'exchange_at_required':
    case 'bad_exchange_at': return 'Pick a day and a time for the gift exchange.'
    case 'bad_draw_at': return 'Pick a day and a time for drawing names.'
    case 'exchange_too_soon': return 'The exchange needs to be at least 40 hours away, so there’s time to join and to buy a gift.'
    case 'exchange_too_late': return 'Hearth’s season ends on 15 January. Pick an exchange day before then.'
    case 'draw_too_late': return 'Names need to be drawn at least a day before the exchange, so there’s time to shop.'
    case 'draw_too_soon': return 'Names can be drawn from an hour from now. Pick a later time.'
    case 'bad_budget': return 'The budget needs a whole number and a currency.'
    case 'bad_reveal': return 'Pick how people find out who their Santa was.'
    // joining
    case 'invite_not_found': return 'This invite link doesn’t work anymore. Ask whoever sent it for a fresh one.'
    case 'circle_drawn': return 'Names have already been drawn in this circle, so that can’t change now.'
    case 'circle_full': return 'This circle is full (2,000 people).'
    case 'display_name_required': return 'Type a name so your Santa knows who you are.'
    case 'name_taken': return 'Someone in this circle already uses that name. Add your last name or an initial, so your Santa can tell you apart.'
    case 'too_many_chips': return 'Up to 3 in each list.'
    case 'bad_chip': return 'Keep each one short (up to 24 letters).'
    case 'please_rephrase': return 'The elves can’t pass that wording. Could you say it another way?'
    case 'wish_has_link': return 'Links go in the wishlist box, not in the wish.'
    case 'wish_has_contact': return 'Leave out phone numbers and emails. Your Santa finds you through the circle.'
    case 'unknown_shop': return 'That wishlist isn’t from a shop Hearth knows. Amazon, Flipkart, Myntra, Etsy, Nykaa and other big shops work.'
    case 'bad_wishlist': return 'That wishlist link doesn’t look right. Copy it again from the shop.'
    case 'bad_linkedin': return 'That LinkedIn doesn’t look right. Paste your profile link (linkedin.com/in/…).'
    case 'bad_x': return 'That X handle doesn’t look right. Try @yourname.'
    case 'bad_instagram': return 'That Instagram handle doesn’t look right. Try @yourname.'
    case 'not_allowed': return 'Something in there isn’t allowed. Check your answers and try again.'
    // organizer tools
    case 'not_organizer': return 'Only the person who started this circle can do that.'
    case 'organizer_cannot_leave': return 'You started this circle, so you can’t leave it. You can delete it instead.'
    case 'not_found': return 'Couldn’t find that circle. It may have been deleted.'
    case 'bad_member': return 'Couldn’t find that person in the circle.'
    // the draw
    case 'not_enough_people': return 'Not enough people yet: 1 gift each needs at least 3 people, 2 gifts need 5, and 3 gifts need 7.'
    case 'circle_too_small': return 'The circle would get too small for everyone to have a Secret Santa (1 gift each needs 3 people, 2 need 5, 3 need 7).'
    case 'cant_slot_in': return 'The sleigh can’t slot you in right now without changing a mission someone has already opened. Ask the organizer, they can sort it out with you.'
    case 'already_drawn': return 'Names have already been drawn in this circle.'
    case 'mission_opened': return 'Someone has already opened their mission, so names can’t be drawn again.'
    case 'code_invalid': return 'That code didn’t work. Codes last 10 minutes: get a fresh one and try again.'
    case 'device_unknown': return 'This Mac isn’t connected any more. Connect it again from the website.'
    case 'draw_failed': return 'The sleigh couldn’t draw names. Try again in a minute.'
    // notes from your Santa
    case 'note_required': return 'Write a few words first.'
    case 'note_has_link': return 'Notes can’t have links. Hints in words work better anyway.'
    case 'note_has_contact': return 'Leave out phone numbers and emails, or they’d know it’s you.'
    case 'notes_closed': return 'Notes are closed now: the exchange has happened.'
    case 'notes_off': return 'They’ve turned off notes. Your gift still says it all.'
    case 'notes_paused': return 'Notes are paused for a little while. Try again later.'
    // the Big Fire
    case 'fire_name_required': return 'Type a first name. A nickname is fine.'
    case 'fire_bad_name': return 'Just letters in the name, please.'
    case 'fire_place_required': return 'Pick your country from the list.'
    case 'fire_wish_required': return 'Write your wish first.'
    case 'fire_born_required': return 'Pick the year you were born.'
    case 'fire_too_young': return 'The Big Fire is for people 16 and over. The cat says sorry.'
    case 'fire_consent_required': return 'Tick the box to say strangers can read your wish.'
    case 'fire_has_link': return 'Leave out links and website names. Wishes are only words.'
    case 'fire_has_contact': return 'Leave out handles, emails and phone numbers. Strangers stay strangers here.'
    case 'fire_paused': return 'The Big Fire is resting for a little while. Try again later.'
    case 'fire_closed': return 'The Big Fire is out for this year.'
    case 'fire_held': return 'Your last wish was reported and is waiting for a person to look at it. You can’t leave another until then.'
    // the reveal
    case 'not_drawn': return 'Names haven’t been drawn yet, so there’s nobody to reveal.'
    case 'already_revealed': return 'The Santas in this circle have already been revealed.'
    case 'exchange_over': return 'The gift exchange has happened, so that can’t change now.'
    default: return 'Something went wrong on our side. Try again in a minute.'
  }
}

// Free, instant checks on what people type: a small word list, no contact details in wishes,
// wishlist links only to known shops, and social handles cleaned up from whatever was pasted.
import { HttpError } from './http'

// ───────── word list ─────────
// Checked after undoing common letter swaps (f*ck, sh1t, @ss, fuuuck). Kept short on purpose: every
// entry was checked against real names, places and gift ideas (Scunthorpe, therapist, pedometer,
// Lund, Philip K. Dick, MC Stan, saali, Fukuoka) so ordinary wishes never trip it.
const ANYWHERE = ['fuck', 'madarchod', 'behenchod', 'bhenchod', 'chutiya', 'chutiye']
const PREFIX = [
  'cunt', 'nigger', 'nigga', 'faggot', 'whore', 'slut', 'porn', 'dildo', 'wank',
  'chutiy', 'madarch', 'maderch', 'behench', 'bhench', 'bhosd', 'bhosad', 'gandu',
]
const WORDS = new Set([
  'ass', 'asshole', 'arse', 'bitch', 'bitches', 'bastard', 'cock', 'pussy', 'shit', 'shitty', 'bullshit', 'twat', 'prick',
  'retard', 'retarded', 'tranny', 'kike', 'chink', 'paki', 'rape', 'raped', 'rapist', 'pedo', 'pedophile', 'paedo',
  'nude', 'nudes', 'horny', 'boobs', 'tits', 'fck', 'fcking', 'fuk', 'fuking',
  'bsdk', 'randi', 'harami', 'kamina', 'gaand', 'jhaant', 'tatti', 'lund', 'lauda', 'loda', 'lodu', 'chodu', 'choda',
])
const SWAPS: Record<string, string> = { '0': 'o', '1': 'i', '!': 'i', '3': 'e', '4': 'a', '@': 'a', '5': 's', '$': 's', '7': 't', '8': 'b' }

function words(text: string): string[] {
  const t = text.toLowerCase().normalize('NFKD').replace(/[\u0300-\u036f]/g, '')
    .replace(/[01!34@5$78]/g, (c) => SWAPS[c] ?? c)
    .replace(/(.)\1{2,}/g, '$1$1')             // fuuuuck → fuuck
    .replace(/(\p{L})[*._-]+(?=\p{L})/gu, '$1') // f*ck, s.h.i.t → fck, shit
  return t.split(/[^\p{L}]+/u).filter(Boolean)
}

function rudeWord(w: string): boolean {
  if (WORDS.has(w) || PREFIX.some((p) => w.startsWith(p))) return true
  const single = w.replace(/(.)\1+/g, '$1') // fuuck → fuck
  return ANYWHERE.some((a) => w.includes(a) || single.includes(a))
}

export function isRude(text: string): boolean {
  const ws = words(text)
  if (ws.some(rudeWord)) return true
  // "f u c k": single letters split by spaces
  const squashed = ws.filter((w) => w.length === 1).join('')
  return squashed.length >= 3 && (WORDS.has(squashed) || ANYWHERE.some((a) => squashed.includes(a)))
}

/** Names, circle names and chips: just the word list. */
export function checkShort(text: string | null | undefined, field: string): void {
  if (text && isRude(text)) throw new HttpError(400, 'please_rephrase', { field })
}

/** Wishes go to one person in your circle. No links (use the wishlist box), no contact details. */
export function checkWish(text: string | null | undefined): void {
  if (!text) return
  if (/https?:\/\/|www\.|\b[a-z0-9-]+\.[a-z]{2,6}\/\S/i.test(text)) {
    throw new HttpError(400, 'wish_has_link')
  }
  if (/[\w.+-]+@[\w-]+\.[\w.]+/.test(text) || /(\d[\s()+.-]*){8,}/.test(text)) {
    throw new HttpError(400, 'wish_has_contact')
  }
  checkShort(text, 'wish')
}

/** Notes from your Santa: same rules as wishes (no links, no contact details, nothing rude), their own codes. */
export function checkNote(text: string): void {
  if (/https?:\/\/|www\.|\b[a-z0-9-]+\.[a-z]{2,6}\/\S/i.test(text)) throw new HttpError(400, 'note_has_link')
  if (/[\w.+-]+@[\w-]+\.[\w.]+/.test(text) || /(\d[\s()+.-]*){8,}/.test(text)) throw new HttpError(400, 'note_has_contact')
  checkShort(text, 'note')
}

// ───────── wishlist links ─────────
const AMAZON = /^(?:[a-z0-9-]+\.)*amazon\.(?:com|in|ca|de|fr|it|es|nl|se|pl|ae|sa|sg|eg|co\.uk|co\.jp|com\.au|com\.mx|com\.br|com\.tr|com\.be)$/
const SHOPS = [
  'amzn.to', 'amzn.in', 'amzn.eu', 'a.co',
  'flipkart.com', 'dl.flipkart.com', 'myntra.com', 'myntr.it', 'nykaa.com', 'nykaafashion.com', 'ajio.com', 'tatacliq.com',
  'meesho.com', 'croma.com', 'firstcry.com', 'pepperfry.com', 'bewakoof.com', 'decathlon.in', 'decathlon.com',
  'etsy.com', 'etsy.me', 'ebay.com', 'ebay.co.uk', 'ebay.de', 'target.com', 'walmart.com', 'bestbuy.com', 'kohls.com',
  'argos.co.uk', 'johnlewis.com', 'ikea.com', 'uniqlo.com', 'hm.com', 'zara.com', 'zalando.de', 'zalando.co.uk',
  'bol.com', 'noon.com', 'lazada.com', 'shopee.com', 'store.steampowered.com', 'goodreads.com', 'bookshop.org',
  'giftster.com', 'elfster.com', 'myregistry.com', 'throne.com', 'wishlist.com',
]

export function knownShop(host: string): boolean {
  const h = host.toLowerCase()
  return AMAZON.test(h) || SHOPS.some((s) => h === s || h.endsWith(`.${s}`))
}

/** Returns a clean https link to a known shop, or null for empty. */
export function cleanWishlist(raw: unknown): string | null {
  if (raw === null || raw === undefined) return null
  if (typeof raw !== 'string') throw new HttpError(400, 'bad_wishlist')
  let s = raw.trim()
  if (!s) return null
  if (!/^https?:\/\//i.test(s)) s = `https://${s}`
  let u: URL
  try {
    u = new URL(s)
  } catch {
    throw new HttpError(400, 'bad_wishlist')
  }
  if (u.username || u.password || u.port) throw new HttpError(400, 'bad_wishlist')
  if (!knownShop(u.hostname)) throw new HttpError(400, 'unknown_shop')
  u.protocol = 'https:'
  u.hash = ''
  const out = u.toString()
  if (out.length > 500) throw new HttpError(400, 'too_long', { max: 500, field: 'wishlist' })
  return out
}

// ───────── socials ─────────
// People paste anything: "@riya", "x.com/riya", "https://www.linkedin.com/in/riya-s/?utm=…". Keep the handle.
function handleFrom(raw: unknown, hosts: RegExp, path: RegExp, ok: RegExp, code: string): string | null {
  if (raw === null || raw === undefined) return null
  if (typeof raw !== 'string') throw new HttpError(400, code)
  let s = raw.trim()
  if (!s) return null
  if (/^(https?:\/\/)?([a-z0-9-]+\.)*[a-z0-9-]+\.[a-z]{2,}\//i.test(s)) {
    let u: URL
    try {
      u = new URL(/^https?:\/\//i.test(s) ? s : `https://${s}`)
    } catch {
      throw new HttpError(400, code)
    }
    if (!hosts.test(u.hostname.toLowerCase())) throw new HttpError(400, code)
    const m = path.exec(u.pathname)
    if (!m?.[1]) throw new HttpError(400, code)
    s = decodeURIComponent(m[1])
  }
  s = s.replace(/^@/, '')
  if (!ok.test(s)) throw new HttpError(400, code)
  return s
}

export const cleanLinkedin = (raw: unknown) =>
  handleFrom(raw, /^([a-z]{2,3}\.)?(www\.)?linkedin\.com$/, /^\/in\/([^/]+)\/?$/, /^[A-Za-z0-9-]{3,100}$/, 'bad_linkedin')
export const cleanX = (raw: unknown) =>
  handleFrom(raw, /^(www\.|mobile\.)?(x|twitter)\.com$/, /^\/([^/]+)\/?$/, /^[A-Za-z0-9_]{1,15}$/, 'bad_x')
export const cleanInstagram = (raw: unknown) =>
  handleFrom(raw, /^(www\.)?instagram\.com$/, /^\/([^/]+)\/?$/, /^[A-Za-z0-9._]{1,30}$/, 'bad_instagram')

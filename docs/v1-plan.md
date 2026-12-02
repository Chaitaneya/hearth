# Hearth v1 plan: "Join the fire" + Secret Santa

*Decided Dec 2 via a design arena: three independent proposals (product, engineering, trust & safety),
an independent judge, then a merge. Target: live by Dec 10, one developer, free tiers.*

## The one big decision

**Strangers stay anonymous. Friends get identity.**

In **The Big Fire** (the public pool), a gift shows only a **first name, a place and a wish** (plus an optional
note). No X/Instagram handles, no "say hi", no links. Handles appear **only inside circles**, where people
already know each other.

All three proposals reached this independently. Why it matters:

- Handles typed into a form can't be verified cheaply this month. X's API is paid, and Instagram's is gone.
  Anyone could attach `@famousperson` or an ex's handle to a wish and send it to thousands of Macs.
- With no handle or link to gain, there's no reason to spam, self-promote or impersonate, and scraping the
  pool yields nothing worth having.
- Hearth still spreads the way you want: **the person who receives a wish shares it** ("a stranger's wish, left
  on my Mac"), and **the person who made a wish shares their own card and tags themselves**.

## 1. Feature decisions

| Feature | Call | Why |
|---|---|---|
| Pixel-room site where the cat asks one question at a time | **Keep** | It's the brand, and the reason people forward the link |
| Email magic link + invisible bot check (Cloudflare Turnstile) | **Keep** | One click. Gives us deletion, circles and bot resistance. No passwords |
| The Big Fire: anonymous wishes delivered to Macs | **Keep** | The core magic. A stranger's wish under your tree |
| Moderation before anything is shown (filters → Claude Haiku) | **Keep** | One screenshot of a slur on someone's Mac ends the project |
| Mac sync: daily fetch that writes `pool.json` | **Keep** | The smallest change that makes gifts real |
| Report button on gift cards | **Keep** | Required when strangers' text reaches your screen |
| Circles (invite code) + Secret Santa draw | **Keep** | Friends and teams are where people come back |
| Nightly Secret Santa notes (circles only) | **Keep** | The "check under the tree every morning" habit |
| Dec 24 reveal, both people opt in | **Keep** | The "IT WAS YOU?!" moment, never forced on anyone |
| Dec 24 "your wish travelled" email | **Keep** | Gives Big Fire senders a reason to come back and share |
| "My wish" card you share yourself | **Keep** | The sender's share loop. You tag yourself |
| Recipient share card (already built) | **Keep** | Add the site URL to its footer |
| Fire count + anonymous crowd; only you see your name tag | **Keep** | Social proof without a scrapeable list of names |
| Kill switches (`signups_open`, `pool_serving`, `circles_open`) | **Keep** | Lets you stop a flood in one click |
| Handles + "say hi" on Big Fire cards | **Cut** | Impersonation, harassment, scraping. Can't be verified in time |
| Public wall of names / "find me by the fire" search | **Cut** | A ready-made directory of name + city, and a place to post slurs as names |
| Leaderboards, rarity counts, "most wished" | **Cut** | Invites farming and brigading, adds no warmth |
| Replies or chat between users | **Cut** | Turns into a chat app that needs live moderation |
| Verified handles for strangers (e.g. sign in with X) | **Later** | The right way to bring tagging back, after Christmas |
| "Warm hands" reaction sent back to a wish's sender | **Later** | Lovely, but needs more Mac UI and per-device limits |
| Company circles with admin / single sign-on | **Later** | Too much for one person this month |

## 2. Each kept feature: why people use it, and how it's protected

**Sign-up + age.**
- *Use:* about 60 seconds, charming.
- *Protected by:*
  - Turnstile, checked on the server.
  - At most 3 sign-ups per IP per hour, and at most 3 Mac devices per IP per day.
  - A blocklist of disposable email domains.
  - Nothing counts until the email link is clicked.
  - Age is a neutral **birth-year dropdown** that doesn't hint at the cutoff. **16+**. We store only
    "age ok" + a timestamp, never the year.

**Wishes + moderation.**
- *Use:* the wish is the content strangers receive.
- *Limits:* name ≤ 20 characters, wish ≤ 120, note ≤ 150.
- **Stage 1, instant filters:** reject URLs, domains, `@`, emails, phone numbers, runs of 6+ digits, and a
  slur list. The cat says why: *"the fire spat that one out. no links or @s, just the wish."*
- **Stage 2, Claude Haiku** classifies: sexual, hate, harassment, self-harm, personal info, promotion,
  signs the writer is a minor, a named real person. Result: approve / reject / hold.
- **Fail closed:** if the AI call fails or the result is unclear, the wish stays *pending* and is never
  served. A cron job retries every 10 minutes. Held items go to a review list in the Supabase dashboard,
  plus a **daily digest email** so nothing sits unseen.
- One wish per account. 5 edits a day, each moderated again. 5 rejected texts lock the account.
- **Place:** a city only if it's in a list of larger cities (GeoNames ≥ 15k people), otherwise just the
  country, so a first name + small town can't identify someone.

**The Big Fire delivery.**
- *Use:* the gift under your tree.
- *Protected by:*
  - The server picks **at most 2 wishes per Mac per day**, choosing the wishes delivered *least* so far.
    Everyone gets similar reach, so spamming gains nothing.
  - No list endpoint, no paging.
  - Each sync also returns `valid_ids`, so a deleted or reported wish disappears from every Mac at its next
    sync, even if it's still unopened under the tree.
  - Rarity stays a cosmetic roll on the Mac. The server never counts or rewards it, so there's nothing to farm.

**Report.**
- One tap on a gift card.
- One report per device per wish, at most 20 reports per device per day, and reports from devices less than
  24 hours old count half.
- **3 reports from different devices hide the wish immediately**, and it goes to the review list.

**Circles + Secret Santa.**
- *Use:* an office or a group chat gets a shared morning ritual and a guessing game.
- *Protected by:*
  - Codes look like `ember-otter-4821`. Only a hash is stored. At most 10 join attempts per IP per hour.
    Codes expire Dec 26, and the owner can rotate them.
  - Cap of 30 members. The owner can remove people.
  - **Lighting the fire** (the draw) closes joining. The owner taps "Light the fire" with 3+ members, and any
    circle that hasn't lit by **Dec 14** auto-lights. The draw is a shuffle where nobody gets themselves.
  - Handles (optional) are stored **per circle membership** and shown only to circle-mates.

**Nightly notes.**
- At most 1 per Santa per day, 150 characters, same moderation as wishes.
- Delivered overnight, only to the giftee's paired Mac.
- **"Mute my Santa"** (from the receiver) stops the notes immediately and quietly tells the owner. We don't
  re-shuffle the draw mid-game, because that could leak who muted whom.
- No reply channel.

**Dec 24 reveal.**
- Happens only if **both** the Santa and the giftee opted in. Default is off, with a nudge on Dec 20 and a
  deadline of Dec 23.
- Otherwise the giftee sees *"your Santa chose to stay a mystery."*
- Muted Santas are never revealed. A reveal shows the Santa's first name to their own giftee only.
- Never happens in The Big Fire.

**Dec 24 "your wish travelled" email** (opt-in).
- *"Your wish landed under 310 trees in 40 cities,"* with your share card.
- Counted only from Macs that synced on **3 or more separate days**, rounded down to the nearest 10, so fake
  installs can't inflate it.

**"My wish" card (site).**
- Rendered only after your wish is approved. Shows your first name, place and wish.
- At share time you can add your own handle. It's printed on the image, never stored, and the image says it
  was posted by them.

**Fire count + crowd.**
- *"You're one of 2,140 by the fire."* Only verified accounts with approved wishes count, rounded to 10,
  cached for a minute.
- The crowd is anonymous pixel characters generated from random ids. Only on your own page is one of them
  highlighted with your name tag.

**Privacy & deletion.**
- **Delete me** (on the site and in every email) hard-deletes everything at once. Your wish leaves every Mac
  at its next sync.
- The consent screen says plainly that a picture someone already saved can't be recalled.
- Salted IP hashes are deleted after 7 days.
- **Everything is wiped Jan 15, 2027**, except anonymous totals.

## 3. Sign-up: what the cat asks

*Five bubbles before the email, two optional steps after.*

1. "mrrp. you found the fire. what should a stranger call you? *(first name is plenty)*"
2. "what year were you born?" *(dropdown)*. If under 16: "this fire's for grown-ups this year. go find a
   cocoa. 🧡" Ends, nothing stored.
3. "where are you warming your paws?" *(city picker; shows "strangers will see: Pune" or just the country)*
4. "what do you wish for this year? a stranger will find it under their tree. *(no links, no @s)*", with an
   optional **[+ tuck in a little note]** link under the box.
5. **Consent + email:** "here's the deal: your first name, place and wish travel to strangers' macs, and they
   might share a picture of it. never your email, never a handle. delete it anytime; it all melts on jan 15."
   - ☐ *(required)* yes, carry my wish
   - ☐ *(optional)* email me on dec 24 to say how far it travelled
   - email field → "check your inbox and click the ember."

**After the magic link:**

6. "big fire with strangers, or a circle of your people?" **[just the big fire] [i have a code]
   [start a circle]**. *Circle only (optional):* "want circle-mates to find you? @x / @instagram, only they
   see it." and "on dec 24, can your match learn it was you? only if they say yes too." **[yes] [stay a mystery]**
7. "got a mac? **[download hearth]** **[connect my mac]**". Connect opens the app through a `hearth://` link.

## 4. Data model (Supabase)

Every table has row-level security with **no public access**. The site and the Mac app talk only to a few
Edge Functions.

| Table | Key fields | Visibility |
|---|---|---|
| `profiles` | id (= auth user), first_name, place_shown, age_ok_at, consent_at, email_opt_in, status | private |
| `wishes` | id, user_id, wish, note, status (pending/approved/rejected/hidden), mod_reason, deliveries | served only via `/gifts` as name + place + wish + note |
| `devices` | id, token_hash, user_id (nullable until paired), sync_days, last_sync_at | private |
| `deliveries` | device_id, item_id, kind, day | private; fairness, dedupe, travel count |
| `reports` | item_id, device_id, reason, created_at | private |
| `circles` | id, name, owner_id, code_hash, code_expires_at, lit_at | private |
| `circle_members` | circle_id, user_id, handle_x, handle_ig, reveal_opt_in, muted_santa, removed_at | handles only to circle-mates |
| `assignments` | circle_id, santa_id, giftee_id | service role only |
| `notes` | id, assignment_id, body, status, deliver_on | giftee's device only |
| `flags` | key, value | service role only (kill switches) |
| `rate_events` | key, window_start, count | service role only |

**Edge Functions.**
- **Site:** `join`, `wish`, `circle` (create / join / rotate / remove / light), `note`, `reveal`, `me`
  (view / delete), `fire` (cached count).
- **Mac:** `device` (get a token, stored in Keychain), `pair` (claim from the `hearth://` link), `gifts`,
  `report`.
- `gifts` returns `{items: [{id, kind: wish | note | reveal, name, place, text, note}], valid_ids}`.

**Mac app changes (honest list):**
- Sync on unlock.
- `hearth://` handler.
- Keychain device token.
- A **"from your Secret Santa"** card style for `kind: note` and `reveal`.
- Report button.
- Prune by `valid_ids`.
- Site URL in the share-card footer.
- If the server is down, it falls back to the demo senders.

## 5. Build plan

- **Dec 3:**
  - Supabase schema + deny-all security, magic link, Turnstile, `rate_events`, `flags`, Jan 15 purge cron.
  - **Release pipeline (no Apple Developer ID):** `scripts/release.sh` → upload `Hearth.zip` to a GitHub
    Release. The site's main button is the one-line `curl … install.sh | bash`, which avoids the
    "can't verify the developer" prompt. A browser download with "Open Anyway" instructions is the
    fallback.
- **Dec 4:** Moderation pipeline (filters → Haiku → pending retry, hold list, daily digest). Red-team it with
  100 nasty strings. `me` + delete.
- **Dec 5:** Site: pixel room + cat flow + city list + consent, wired to `join` / `wish`.
- **Dec 6:** Mac: device token, `gifts` → pool.json, `valid_ids` prune, report button, footer URL. Fair
  delivery on the server.
- **Dec 7:** **Soft-launch The Big Fire to friends.** Fire count + anonymous crowd + "my wish" card. Watch the
  moderation logs.
- **Dec 8:** Circles: create / join / rotate / remove / light, hashed codes, pairing link.
- **Dec 9:** Notes + overnight delivery + mute, note/reveal card on the Mac, reveal opt-ins.
- **Dec 10:** Scripted abuse run (bot sign-ups, scrape attempt, report brigade, code brute-force). Public launch.
- **Dec 20 / 24:** Scheduled reveal nudge, reveal, travel emails (Resend free tier).

**If time runs short, cut in this order:**
1. Your own highlighted character (the count alone is fine).
2. Nightly notes (circles become a private wish pool + reveal).
3. The "my wish" card (the recipient card already spreads).
4. The travel email becomes a plain thank-you.

**Never cut:** moderation before display, age gate, report, delete, rate limits, kill switches, reveal opt-in.

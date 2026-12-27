# Hearth web

The sign-up website and the API, served by one free Cloudflare Worker:
static pages from `dist/` (free and unlimited) and `/api/*` from `worker/`.

```bash
npm install
npm run dev          # site with live reload on http://localhost:5173
npm run dev:api      # site + API on http://localhost:8787 (reads .dev.vars)
npm run typecheck
npm run deploy       # build and publish (needs `npx wrangler login` once)
npm run local        # whole site + API on http://localhost:8790 with a throwaway database (prints fake sign-ins)
test/run-api.sh      # end-to-end API test, no accounts needed
../supabase/test/run.sh   # database tests + race tests (two sessions at once), no accounts needed
```

API (all JSON, signed-in calls send `Authorization: Bearer <Supabase token>`):

| | |
|---|---|
| `GET /api/me` · `POST /api/me/name` | who you are, your circles |
| `POST /api/circles` | start a circle |
| `GET /api/invite/:code` | invite preview (no sign-in) |
| `POST /api/invite/:code/join` | join, or save new answers |
| `GET /api/circles/:id` | your answers; organizers also get who joined (never wishes) |
| `POST /api/circles/:id/settings` · `/new-invite` · `/remove` · `/leave` · `DELETE /api/circles/:id` | organizer tools, leaving |
| `POST /api/circles/:id/draw` | organizer draws names early, or again (`{"redraw": true}`) while nobody has opened their mission |
| `GET /api/missions` · `POST /api/missions/:id/open` | your own giftee(s); mark one opened |
| `POST /api/connect/start` · `GET /api/devices` · `POST /api/devices/:id/revoke` | Connect my Mac (website): a one-time code, your Macs, disconnect |
| `POST /api/connect/finish` · `GET /api/device/sync` · `POST /api/device/open` · `POST /api/device/disconnect` | the Mac app, with `Authorization: Device <key>` |
| `GET /api/fire` · `POST /api/fire` · `DELETE /api/fire` | the Big Fire: your wish and how far it has travelled, leave or change it, delete it |
| `POST /api/fire/gifts` · `POST /api/fire/report` | the Mac app, with a random key it made up: up to 2 new wishes a day and which old ones are gone; report one |

The Big Fire: a wish passes `checks.ts`, then Llama Guard on Workers AI (`guard.ts`, free allowance), before a Mac can get
it. Unanswered checks are retried by the 5-minute timer, which also deletes everything when the season ends. To review a
reported wish, open `hearth.bigfire_wishes` in Supabase (status `held`). To let it through, set its status to `ok` and the
writer's `hearth.profiles.fire_held` to false. The flag `bigfire_paused` stops it all. Test the Mac side with
`HEARTH_API=http://localhost:8790 .build/debug/Hearth --firetest "$TMPDIR/hearth-local-sessions.json"`.

Connect my Mac: the website makes an 8-character code (10 minutes) and opens `hearth://connect?code=…`; the app trades it
for a device key kept in a file only you can read, and syncs on launch, wake, unlock and every 6 hours. Test the Mac side against the
local stack: `HEARTH_API=http://localhost:8790 .build/debug/Hearth --santatest <code>`.

Draw day: a cron trigger (every 5 minutes, `wrangler.toml`) calls `api_draw_due`, which draws every circle whose
draw time has come. The draw itself runs in the database (`0003_draw.sql`), in one transaction, and is checked
against every rule before it's kept.

Text checks live in `worker/checks.ts`: a word list, no links or contact details in wishes, wishlist links
only from known shops, and social links trimmed to handles.

- `src/partials/` header, footer and the pixel room shared by every page.
- `public/sprites/` exported from the Mac app: `swift build -c release && .build/release/Hearth --sprites web/public/sprites`.
- Settings: copy `.env.example` → `.env` (public values) and `.dev.vars.example` → `.dev.vars` (secrets, never committed).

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
../supabase/test/run.sh   # database tests, no accounts needed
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

Text checks live in `worker/checks.ts`: a word list, no links or contact details in wishes, wishlist links
only from known shops, and social links trimmed to handles.

- `src/partials/` header, footer and the pixel room shared by every page.
- `public/sprites/` exported from the Mac app: `swift build -c release && .build/release/Hearth --sprites web/public/sprites`.
- Settings: copy `.env.example` → `.env` (public values) and `.dev.vars.example` → `.dev.vars` (secrets, never committed).

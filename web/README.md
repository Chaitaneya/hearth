# Hearth web

The sign-up website and the API, served by one free Cloudflare Worker:
static pages from `dist/` (free and unlimited) and `/api/*` from `worker/`.

```bash
npm install
npm run dev          # site with live reload on http://localhost:5173
npm run dev:api      # site + API on http://localhost:8787 (reads .dev.vars)
npm run typecheck
npm run deploy       # build and publish (needs `npx wrangler login` once)
test/run-api.sh      # end-to-end API test, no accounts needed
../supabase/test/run.sh   # database tests, no accounts needed
```

- `src/partials/` header, footer and the pixel room shared by every page.
- `public/sprites/` exported from the Mac app: `swift build -c release && .build/release/Hearth --sprites web/public/sprites`.
- Settings: copy `.env.example` → `.env` (public values) and `.dev.vars.example` → `.dev.vars` (secrets, never committed).

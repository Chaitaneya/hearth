import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { defineConfig, loadEnv, type Plugin } from 'vite'

const root = import.meta.dirname
const pages = ['index', 'start', 'join', 'fire', 'connect', 'manage', 'mission', 'privacy', '404']

/**
 * Tiny HTML includes so every page ships real markup (no flash, works before JS):
 *   <!--#head-->  <!--#header-->  <!--#footer-->  <!--#room-->  <!--#room small-->
 * The room's tree lights come from the Mac app's exported sprites.json, so they sit exactly where the app puts them.
 */
function partials(env: Record<string, string>): Plugin {
  const read = (name: string) => readFileSync(resolve(root, 'src/partials', name), 'utf8')
  const sprites = JSON.parse(readFileSync(resolve(root, 'public/sprites/sprites.json'), 'utf8')) as {
    px: number
    anchors: Record<string, number[]>
    lightColors: string[]
  }
  const lights = Object.entries(sprites.anchors)
    .filter(([k]) => k.startsWith('tree.light'))
    .map(([, [x = 0, y = 0, c = 0]], i) => {
      // anchors are in points from the tree's top-left; convert to art pixels (centre of a 3×3 sprite)
      const ax = Math.round(x / sprites.px - 1.5), ay = Math.round(y / sprites.px - 1.5)
      return `<i class="light" style="--lx:${ax};--ly:${ay};--lc:${c};--d:${(i * 0.37) % 2.4}s"></i>`
    })
    .join('')

  // The footer credit: the maker's name links to LinkedIn, then LinkedIn and X. A link only shows once it's set
  // (VITE_CREDIT_LINKEDIN, VITE_CREDIT_X in web/.env); the placeholder from .env.example doesn't count.
  const real = (u?: string) => (u && /^https:\/\//.test(u) && !/YOUR-HANDLE/i.test(u) ? u : '')
  const linkedin = real(env.VITE_CREDIT_LINKEDIN), x = real(env.VITE_CREDIT_X)
  const link = (href: string, text: string) => `<a href="${href}" rel="me noopener" target="_blank">${text}</a>`
  const credit = [
    linkedin ? link(linkedin, 'Chaitanya Pareek') : 'Chaitanya Pareek',
    ...(linkedin ? [link(linkedin, 'LinkedIn')] : []),
    ...(x ? [link(x, 'X')] : []),
  ].join(' · ')

  return {
    name: 'hearth-partials',
    transformIndexHtml(html) {
      return html
        .replace('<!--#head-->', read('head.html').replace('{{site}}', (env.VITE_SITE_URL ?? '').replace(/\/+$/, '')))
        .replace('<!--#header-->', read('header.html'))
        .replace('<!--#footer-->', read('footer.html').replace('{{credit}}', credit))
        .replace(/<!--#room( small)?-->/, (_m, small) =>
          read('room.html').replace('{{size}}', small ? 'room--small' : '').replace('{{lights}}', lights))
    },
  }
}

/** In `vite dev`, serve /join/<code> and /manage/<id> like production's _redirects does. */
function prettyRoutes(): Plugin {
  return {
    name: 'hearth-pretty-routes',
    configureServer(server) {
      server.middlewares.use((req, _res, next) => {
        const m = /^\/(join|manage)\/[^/?#]+/.exec(req.url ?? '')
        if (m) req.url = `/${m[1]}.html`
        else if (/^\/(start|fire|connect|mission|privacy)\/?(\?.*)?$/.test(req.url ?? '')) {
          req.url = req.url!.replace(/^\/([a-z]+)\/?/, '/$1.html')
        }
        next()
      })
    },
  }
}

export default defineConfig(({ mode }) => {
  const env = loadEnv(mode, root, 'VITE_')
  return {
    plugins: [partials(env), prettyRoutes()],
    build: {
      target: 'es2022',
      rollupOptions: { input: Object.fromEntries(pages.map((p) => [p, resolve(root, `${p}.html`)])) },
    },
    server: {
      port: 5173,
      // `npm run dev:api` runs the Worker on 8787; the site talks to it as if it were the same address.
      proxy: { '/api': 'http://127.0.0.1:8787' },
    },
  }
})

import '../main'

// The 3D world loads after the page is up, only where it will run well. Otherwise the page reads as a
// normal page over a night sky, with the 2D room.

const host = document.getElementById('world')
const chapters = [...document.querySelectorAll<HTMLElement>('.ch')]
const mission = document.querySelector<HTMLElement>('[data-mission]')
const card = document.querySelector<HTMLElement>('.gift-card')

function wants3d() {
  if (matchMedia('(prefers-reduced-motion: reduce)').matches) return false
  const nav = navigator as Navigator & { connection?: { saveData?: boolean }; deviceMemory?: number }
  if (nav.connection?.saveData) return false
  if (nav.deviceMemory !== undefined && nav.deviceMemory < 2) return false
  try {
    const c = document.createElement('canvas')
    return !!(c.getContext('webgl2') ?? c.getContext('webgl'))
  } catch {
    return false
  }
}

// wishes drifting past in the Big Fire chapter
const wishes = [
  '“to see real snow for the first time” · Omar, Cairo',
  '“a quiet morning with good coffee and zero notifications” · Kenji, Osaka',
  '“to finally finish the novel I started in 2019” · Lena, Berlin',
  '“that everyone lonely this December finds someone to talk to” · Hana, Seoul',
  '“to land the design job I’ve been dreaming about” · Maya, Bengaluru',
  '“to ship my first app before New Year” · Ethan, Dublin',
]
const ticker = document.querySelector<HTMLElement>('[data-ticker]')
let w = 0
if (ticker) setInterval(() => {
  w = (w + 1) % wishes.length
  ticker.classList.remove('is-in')
  setTimeout(() => { ticker.textContent = wishes[w]!; ticker.classList.add('is-in') }, 350)
}, 4200)

if (!(host && wants3d())) {
  void import('../lib/snow2d').then((m) => m.mountSnow2d())
} else {
  const start = () => import('../world').then((m) => m.mountWorld(host, chapters, {
    onChapter(i) {
      chapters.forEach((c, j) => c.classList.toggle('is-active', j === i))
      document.body.dataset.ch = String(i)
    },
    onMission(shown) { mission?.classList.toggle('is-shown', shown) },
    onGiftOpened([name, city, wish]) {
      if (!card) return
      card.querySelector('[data-who]')!.textContent = `${name} · ${city}`
      card.querySelector('[data-wish]')!.textContent = `“${wish}”`
      card.hidden = false
      card.querySelector<HTMLButtonElement>('button')!.onclick = () => { card.hidden = true }
    },
  })).catch((e) => console.warn('3D world unavailable', e))
  if ('requestIdleCallback' in window) requestIdleCallback(start, { timeout: 900 })
  else setTimeout(start, 150)
}

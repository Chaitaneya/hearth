// Playful 2D pixel snow for pages without the 3D world. Flakes fall with wind and turbulence, your pointer
// (or finger) shoves them around, a click sends a flurry, and they pile up along the bottom of the screen.
// The pile slides like real snow (steep steps tumble down) and you can kick it back into the air.
// Drawn into a small buffer (1 pixel = 3 CSS px) and scaled up crisp. Paused when the tab is hidden.

const PXL = 3

export function mountSnow2d() {
  if (matchMedia('(prefers-reduced-motion: reduce)').matches) return
  const canvas = document.createElement('canvas')
  canvas.className = 'snow2d'
  canvas.setAttribute('aria-hidden', 'true')
  document.body.prepend(canvas)
  const c = canvas.getContext('2d')!

  let W = 0, H = 0
  let pile = new Float32Array(0)
  const N = 170
  const fx = new Float32Array(N), fy = new Float32Array(N), vx = new Float32Array(N), vy = new Float32Array(N)
  const fall = new Float32Array(N), size = new Uint8Array(N)

  function resize() {
    const old = pile
    W = Math.ceil(innerWidth / PXL)
    H = Math.ceil(innerHeight / PXL)
    canvas.width = W
    canvas.height = H
    pile = new Float32Array(W)
    pile.set(old.subarray(0, Math.min(old.length, W)))
  }
  resize()
  addEventListener('resize', resize)
  for (let i = 0; i < N; i++) spawn(i, Math.random() * H)

  function spawn(i: number, y = -2) {
    fx[i] = Math.random() * W
    fy[i] = y
    fall[i] = 9 + Math.random() * 12
    vx[i] = 0
    vy[i] = fall[i]!
    size[i] = Math.random() < 0.18 ? 2 : 1
  }

  // the hand
  const hand = { x: -999, y: -999, vx: 0, vy: 0, at: 0, burst: false }
  function move(cx: number, cy: number) {
    const x = cx / PXL, y = cy / PXL, now = performance.now()
    const dt = Math.max(0.008, (now - hand.at) / 1000)
    if (now - hand.at < 150) {
      const cap = (v: number) => Math.max(-600, Math.min(600, v))
      hand.vx = hand.vx * 0.5 + cap((x - hand.x) / dt) * 0.5
      hand.vy = hand.vy * 0.5 + cap((y - hand.y) / dt) * 0.5
    } else hand.vx = hand.vy = 0
    hand.x = x; hand.y = y; hand.at = now
  }
  addEventListener('pointermove', (e) => move(e.clientX, e.clientY), { passive: true })
  addEventListener('touchmove', (e) => { const t = e.touches[0]; if (t) move(t.clientX, t.clientY) }, { passive: true })
  addEventListener('pointerdown', (e) => {
    if ((e.target as HTMLElement).closest('a, button, input, textarea, select, label, .bubble, .gift-card')) return
    move(e.clientX, e.clientY)
    hand.burst = true
  })

  let t = 0, last = performance.now(), acc = 0, raf = 0
  function frame(now: number) {
    raf = requestAnimationFrame(frame)
    const dt = Math.min(0.1, (now - last) / 1000)
    last = now
    acc += dt
    if (acc < 1 / 30) return
    const step = acc
    acc = 0
    t += step
    hand.vx *= Math.exp(-step * 6)
    hand.vy *= Math.exp(-step * 6)
    const handOn = now - hand.at < 2500
    const gust = 6 * Math.sin(t * 0.21) + 4 * Math.sin(t * 0.53 + 2)
    const relax = 1 - Math.exp(-step * 1.3)
    const R = 34, RB = 60

    for (let i = 0; i < N; i++) {
      vx[i]! += (gust + Math.sin(t * 1.1 + i * 1.9) * 5 - vx[i]!) * relax
      vy[i]! += (fall[i]! - vy[i]!) * relax
      if (handOn) {
        const dx = fx[i]! - hand.x, dy = fy[i]! - hand.y
        const d = Math.hypot(dx, dy)
        const reach = hand.burst ? RB : R
        if (d < reach) {
          const f = 1 - d / reach, ff = f * f
          const ux = dx / (d + 0.01), uy = dy / (d + 0.01)
          if (hand.burst) { vx[i]! += ux * 140 * f; vy[i]! += uy * 140 * f - 40 * f }
          else {
            vx[i]! += (hand.vx * 0.6 - vx[i]!) * ff * 0.4 + ux * 30 * ff
            vy[i]! += (hand.vy * 0.6 - vy[i]!) * ff * 0.4 + uy * 30 * ff
          }
        }
      }
      fx[i]! += vx[i]! * step
      fy[i]! += vy[i]! * step
      if (fx[i]! < 0) fx[i]! += W
      if (fx[i]! >= W) fx[i]! -= W
      if (fy[i]! < -20) fy[i] = -20
      const col = Math.floor(fx[i]!)
      if (fy[i]! >= H - (pile[col] ?? 0)) {                 // landed: the pile grows a little
        if (col >= 0 && col < W) pile[col] = Math.min(16, pile[col]! + 0.3 * size[i]!)
        spawn(i)
      }
    }
    hand.burst = false

    // the pile: steep steps tumble to the side (avalanche), it slowly melts, and a fast hand kicks it up
    for (let x = 0; x < W - 1; x++) {
      const d = pile[x]! - pile[x + 1]!
      if (d > 1.5) { pile[x]! -= 0.5; pile[x + 1]! += 0.5 }
      else if (d < -1.5) { pile[x]! += 0.5; pile[x + 1]! -= 0.5 }
    }
    const speed = Math.hypot(hand.vx, hand.vy)
    if (handOn && speed > 40) {
      const x0 = Math.max(0, Math.floor(hand.x - 6)), x1 = Math.min(W - 1, Math.ceil(hand.x + 6))
      for (let x = x0; x <= x1; x++) {
        if (hand.y < H - pile[x]! - 6 || pile[x]! < 1) continue
        pile[x]! -= 0.6
        const i = Math.floor(Math.random() * N)              // reuse a flake as a kicked-up clump
        fx[i] = x; fy[i] = H - pile[x]! - 1
        vx[i] = hand.vx * 0.5 + (Math.random() - 0.5) * 30
        vy[i] = -40 - Math.random() * 50
      }
    }
    for (let x = 0; x < W; x++) pile[x] = Math.max(0, pile[x]! - step * 0.04)

    // draw
    c.clearRect(0, 0, W, H)
    c.fillStyle = 'rgba(238,243,255,0.9)'
    for (let i = 0; i < N; i++) c.fillRect(Math.floor(fx[i]!), Math.floor(fy[i]!), size[i]!, size[i]!)
    for (let x = 0; x < W; x++) {
      const h = Math.round(pile[x]!)
      if (h <= 0) continue
      c.fillStyle = '#c9d4f5'
      c.fillRect(x, H - h, 1, h)
      c.fillStyle = '#eef3ff'
      c.fillRect(x, H - h, 1, Math.min(h, 2))
      if ((x * 7 + h) % 23 === 0) { c.fillStyle = '#ffffff'; c.fillRect(x, H - h, 1, 1) }
    }
  }
  const run = () => { if (!raf && !document.hidden) { last = performance.now(); raf = requestAnimationFrame(frame) } }
  document.addEventListener('visibilitychange', () => { if (document.hidden) { cancelAnimationFrame(raf); raf = 0 } else run() })
  run()
}

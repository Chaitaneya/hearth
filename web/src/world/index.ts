// The landing page's world: one pixel-rendered 3D scene behind the whole page. Scrolling flies the camera
// through the story: the valley at night → the cabin → it opens like a gift box → draw day → the Big Fire.

import { AmbientLight, DirectionalLight, PerspectiveCamera, Raycaster, Scene, Vector2, Vector3, WebGLRenderer, type Intersection } from 'three'
import { pixelSheet, sheet, smooth, type Sprite } from './kit'
import { buildOutside, type Hand } from './outside'
import { buildRoom } from './room'

export interface WorldHooks {
  onChapter?(i: number): void
  onGiftOpened?(example: readonly [string, string, string]): void
  onMission?(shown: boolean): void
}

interface Shot { pos: Vector3; target: Vector3; fov: number }

const lantern = () => pixelSheet([
  '.yyy.',
  'ooooo',
  'oOOOo',
  'oOYOo',
  'oOOOo',
  'ooooo',
  '.r.r.',
], { y: '#ffd84a', o: '#e5603b', O: '#ff9a2e', Y: '#fff3c4', r: '#a8242a' })

export async function mountWorld(host: HTMLElement, chapters: HTMLElement[], hooks: WorldHooks = {}) {
  const [room, sleighSheet] = await Promise.all([buildRoom(), sheet('sleigh', 2)])

  const renderer = new WebGLRenderer({ antialias: false, powerPreference: 'low-power' })
  renderer.setPixelRatio(1)
  renderer.setClearColor(0x0b1230, 1)
  const canvas = renderer.domElement
  canvas.className = 'world__canvas'
  canvas.setAttribute('aria-hidden', 'true')

  const scene = new Scene()
  const camera = new PerspectiveCamera(30, 1, 4, 14000)
  scene.add(new AmbientLight(0x7a86c8, 0.8))
  const moonLight = new DirectionalLight(0xb8c8ff, 0.9)
  moonLight.position.set(-900, 1500, -4200)
  scene.add(moonLight)
  scene.add(room.group)
  const outside = buildOutside(scene, sleighSheet, lantern())
  room.onGiftOpened = (ex) => hooks.onGiftOpened?.(ex)

  // ───────── framing ─────────

  let P = 1, bw = 1, bh = 1, aspect = 1, narrow = false
  const shots: Shot[] = []

  function roomShot(target: Vector3, yawDeg: number, pitchDeg: number, zoom: number): Shot {
    const fov = 22
    const tanH = Math.tan((fov * Math.PI) / 360)
    const fitW = narrow ? 150 : 214
    const visH = Math.max(146, fitW / aspect) * zoom
    const d = visH / 2 / tanH
    const yaw = (yawDeg * Math.PI) / 180, pitch = (pitchDeg * Math.PI) / 180
    return { fov, target, pos: target.clone().add(new Vector3(Math.sin(yaw) * Math.cos(pitch), Math.sin(pitch), Math.cos(yaw) * Math.cos(pitch)).multiplyScalar(d)) }
  }

  function layoutShots() {
    shots.length = 0
    shots.push(
      { pos: new Vector3(420, 360, 1650), target: new Vector3(-40, 240, -500), fov: narrow ? 52 : 40 },   // 0 the valley
      { pos: new Vector3(330, 150, 660), target: new Vector3(-6, 88, 0), fov: narrow ? 44 : 32 },         // 1 the cabin
      roomShot(new Vector3(narrow ? 18 : 26, 46, 2), 16, 13, narrow ? 1.0 : 1.22),                        // 2 the room
      roomShot(new Vector3(narrow ? 46 : 52, 44, -4), 24, 15, narrow ? 0.95 : 1.05),                      // 3 draw day
      { pos: new Vector3(160, 520, 1250), target: new Vector3(-80, 640, -1400), fov: narrow ? 56 : 44 },  // 4 the Big Fire
      { pos: new Vector3(-460, 300, 1400), target: new Vector3(0, 190, -400), fov: narrow ? 50 : 38 },    // 5 come in
    )
  }

  function resize() {
    const w = innerWidth, h = innerHeight
    const dpr = Math.min(window.devicePixelRatio || 1, 3)
    const devW = Math.round(w * dpr), devH = Math.round(h * dpr)
    aspect = w / h
    narrow = aspect < 0.9
    P = Math.max(1, Math.round(Math.min(devH / 300, devW / (narrow ? 230 : 380))))
    bw = Math.ceil(devW / P)
    bh = Math.ceil(devH / P)
    renderer.setSize(bw, bh, false)
    canvas.style.width = `${(bw * P) / dpr}px`
    canvas.style.height = `${(bh * P) / dpr}px`
    camera.aspect = bw / bh
    // leave room for the words: subject sits right of centre on wide screens, above them on phones
    camera.setViewOffset(bw, bh, narrow ? 0 : -Math.round(bw * 0.17), narrow ? Math.round(bh * 0.2) : 0, bw, bh)
    layoutShots()
    measure()
  }

  // ───────── scroll → story position k (0 … chapters-1) ─────────

  let anchors: number[] = []
  function measure() {
    anchors = chapters.map((c) => Math.max(0, c.offsetTop + c.offsetHeight / 2 - innerHeight / 2))
  }
  function scrollK() {
    const y = scrollY
    if (y <= anchors[0]!) return 0
    for (let i = 0; i < anchors.length - 1; i++) {
      const a = anchors[i]!, b = anchors[i + 1]!
      if (y < b) return i + (y - a) / Math.max(1, b - a)
    }
    return anchors.length - 1
  }

  const lean = { x: 0, y: 0, tx: 0, ty: 0 }
  addEventListener('pointermove', (e) => {
    if (e.pointerType !== 'mouse') return
    lean.tx = (e.clientX / innerWidth) * 2 - 1
    lean.ty = (e.clientY / innerHeight) * 2 - 1
  }, { passive: true })

  const tmpPos = new Vector3(), tmpTarget = new Vector3(), offset = new Vector3()
  function placeCamera(k: number, t: number) {
    const i = Math.min(shots.length - 2, Math.floor(k))
    const f = k - i
    const e = f * f * f * (f * (f * 6 - 15) + 10)       // smootherstep: the camera settles at each chapter
    const a = shots[i]!, b = shots[i + 1]!
    tmpPos.lerpVectors(a.pos, b.pos, e)
    tmpTarget.lerpVectors(a.target, b.target, e)
    camera.fov = a.fov + (b.fov - a.fov) * e
    // gentle sway + lean toward the pointer, by orbiting the target a little
    lean.x += (lean.tx - lean.x) * 0.05
    lean.y += (lean.ty - lean.y) * 0.05
    offset.subVectors(tmpPos, tmpTarget)
    const yaw = (2.2 * Math.sin(t * 0.13) + 6 * lean.x) * (Math.PI / 180)
    const cos = Math.cos(yaw), sin = Math.sin(yaw)
    offset.set(offset.x * cos + offset.z * sin, offset.y - lean.y * offset.length() * 0.03 + Math.sin(t * 0.21) * offset.length() * 0.006, -offset.x * sin + offset.z * cos)
    camera.position.copy(tmpTarget).add(offset)
    camera.lookAt(tmpTarget)
    camera.updateProjectionMatrix()
  }

  // ───────── taps (only while you're inside) ─────────

  let k = 0, clock = 0
  const ray = new Raycaster()
  const ndc = new Vector2()
  const inside = () => k > 1.75 && k < 3.4
  function pick(e: PointerEvent): Intersection | undefined {
    if (!inside()) return
    const r = canvas.getBoundingClientRect()
    ndc.set(((e.clientX - r.left) / r.width) * 2 - 1, -((e.clientY - r.top) / r.height) * 2 + 1)
    ray.setFromCamera(ndc, camera)
    return ray.intersectObjects(room.tappable, false).find((hit) => {
      const s = hit.object.userData.sprite as Sprite | undefined
      return hit.object.visible && s && hit.uv && s.opaqueAt(hit.uv)
    })
  }
  // your hand in the snow: pointer or finger position + velocity, in canvas NDC
  const hand: Hand = { x: 0, y: 0, vx: 0, vy: 0, active: false, burst: false }
  let handAt = 0
  function moveHand(clientX: number, clientY: number) {
    const r = canvas.getBoundingClientRect()
    const nx = ((clientX - r.left) / r.width) * 2 - 1, ny = -((clientY - r.top) / r.height) * 2 + 1
    const now = performance.now()
    const dt = Math.max(0.008, (now - handAt) / 1000)
    if (hand.active && now - handAt < 150) {
      const cap = (v: number) => Math.max(-9, Math.min(9, v))
      hand.vx = hand.vx * 0.5 + cap((nx - hand.x) / dt) * 0.5
      hand.vy = hand.vy * 0.5 + cap((ny - hand.y) / dt) * 0.5
    } else hand.vx = hand.vy = 0
    hand.x = nx; hand.y = ny; hand.active = true; handAt = now
  }
  addEventListener('pointermove', (e) => moveHand(e.clientX, e.clientY), { passive: true })
  addEventListener('touchmove', (e) => { const t0 = e.touches[0]; if (t0) moveHand(t0.clientX, t0.clientY) }, { passive: true })
  document.documentElement.addEventListener('mouseleave', () => { hand.active = false })

  // the page sits on top of the canvas; listen on the window and test what's under the pointer
  addEventListener('pointerdown', (e) => {
    if ((e.target as HTMLElement).closest('a, button, input, .gift-card')) return
    const hit = pick(e)
    if (hit) { room.tap(hit.object, clock); return }
    moveHand(e.clientX, e.clientY)
    hand.burst = true                                    // tapped empty sky: a flurry
  })
  addEventListener('pointermove', (e) => {
    if (e.pointerType !== 'mouse') return
    document.body.classList.toggle('world-hover', !!pick(e))
  }, { passive: true })

  // ───────── the loop: 30 fps, paused when hidden ─────────

  let last = performance.now(), acc = 0, raf = 0, chapterShown = -1, missionShown = false, lastK = 0
  let nextSleigh = 0

  function frame(now: number) {
    raf = requestAnimationFrame(frame)
    const dt = Math.min(0.1, (now - last) / 1000)
    last = now
    acc += dt
    if (acc < 1 / 30) return
    const step = acc
    acc = 0
    clock += step
    const t = clock

    const kt = scrollK()
    k += (kt - k) * (1 - Math.exp(-step * 5))
    if (Math.abs(kt - k) < 0.0005) k = kt

    const open = smooth(1.3, 1.95, k) * (1 - smooth(3.45, 3.95, k))
    const lanterns = smooth(3.3, 3.85, k)
    let sleigh = false
    if ((lastK < 0.5 && k >= 0.5) || (t > nextSleigh && (k < 1.4 || k > 3.6))) { sleigh = true; nextSleigh = t + 24 }
    lastK = k

    if (k > 2.55 && k < 3.6) room.dropMission(t)
    else if (k < 2.3 || k > 3.9) room.resetMission()
    const showMission = room.missionLanded(t) && k > 2.6 && k < 3.45
    if (showMission !== missionShown) { missionShown = showMission; hooks.onMission?.(showMission) }

    const ch = Math.round(k)
    if (ch !== chapterShown) { chapterShown = ch; hooks.onChapter?.(ch) }

    placeCamera(k, t)
    room.update(t, step, camera)
    hand.vx *= Math.exp(-step * 5)
    hand.vy *= Math.exp(-step * 5)
    if (performance.now() - handAt > 2500) hand.active = false
    outside.update(t, step, camera, { open, lanterns, sleigh, hand })
    renderer.render(scene, camera)
  }

  const run = () => { if (!raf && !document.hidden) { last = performance.now(); raf = requestAnimationFrame(frame) } }
  const stop = () => { cancelAnimationFrame(raf); raf = 0 }
  document.addEventListener('visibilitychange', () => (document.hidden ? stop() : run()))
  addEventListener('resize', resize)
  new ResizeObserver(measure).observe(document.body)

  resize()
  k = scrollK()
  placeCamera(k, 0)
  host.prepend(canvas)
  renderer.render(scene, camera)
  requestAnimationFrame(() => document.body.classList.add('has-world'))
  run()
}

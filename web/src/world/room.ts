// The cozy room inside the cabin: the Mac app's fireplace, tree, cat and gifts in a little 3D room,
// lit by the fire. Everything reacts to taps the way it does on the Mac.

import {
  BoxGeometry, CircleGeometry, Color, ExtrudeGeometry, Group, Mesh, MeshBasicMaterial, MeshLambertMaterial, Path,
  PlaneGeometry, PointLight, Shape, type Camera, type Object3D,
} from 'three'
import { glowMesh, paint, Particles, pixelSheet, rnd, sheet, Sprite, type Sheet } from './kit'

export const ROOM = { left: -108, right: 112, back: -50, front: 58, height: 124 }
export const FIRE = { x: -56 }
export const TREE = { x: 68, z: -28 }
export const CAT = { x: -10, z: -12 }
export const WIN = { x0: -16, x1: 38, y0: 54, y1: 100 }

export interface Room {
  group: Group
  tappable: Object3D[]
  fireLight: PointLight
  update(t: number, step: number, camera: Camera): void
  tap(o: Object3D, t: number): void
  /** Draw day: the mission gift falls from the sky and lands under the tree. */
  dropMission(t: number): void
  resetMission(): void
  missionLanded(t: number): boolean
  onGiftOpened?: (example: readonly [string, string, string]) => void
}

const EXAMPLES = [
  ['Omar', 'Cairo', 'to see real snow for the first time'],
  ['Kenji', 'Osaka', 'a quiet morning with good coffee and zero notifications'],
  ['Maya', 'Bengaluru', 'to land the design job I’ve been dreaming about'],
  ['Lena', 'Berlin', 'to finally finish the novel I started in 2019'],
  ['Hana', 'Seoul', 'that everyone lonely this December finds someone to talk to'],
  ['Aarav', 'Pune', 'that my grandmother’s garden blooms again this spring'],
  ['Ethan', 'Dublin', 'to ship my first app before New Year'],
] as const

// ───────── painted textures ─────────

export function wallTexture(w: number, h: number) {
  const r = rnd(7)
  return paint(w, h, (c) => {
    const panel = 34
    c.fillStyle = '#6a3532'
    c.fillRect(0, 0, w, h - panel)
    for (let x = 0; x < w; x += 12) {
      c.fillStyle = '#74403a'
      c.fillRect(x, 0, 5, h - panel)
      for (let y = 6 + ((x / 12) % 2) * 9; y < h - panel - 4; y += 18) {
        c.fillStyle = '#b07a4e'
        c.fillRect(x + 8, y, 1, 1)
        c.fillRect(x + 7, y + 1, 3, 1)
        c.fillRect(x + 8, y + 2, 1, 1)
      }
    }
    c.fillStyle = '#8a5a3a'
    c.fillRect(0, h - panel - 3, w, 2)
    c.fillStyle = '#3a2116'
    c.fillRect(0, h - panel - 1, w, 1)
    for (let x = 0; x < w; x += 10) {
      c.fillStyle = x % 20 ? '#5a3524' : '#55321f'
      c.fillRect(x, h - panel, 10, panel)
      c.fillStyle = '#3d2418'
      c.fillRect(x, h - panel, 1, panel)
      if (r() > 0.5) { c.fillStyle = '#4c2c1c'; c.fillRect(x + 3 + Math.floor(r() * 5), h - panel + 6 + Math.floor(r() * 20), 1, 3) }
    }
    c.fillStyle = '#2c1910'
    c.fillRect(0, h - 4, w, 4)
  })
}

function floorTexture() {
  const W = ROOM.right - ROOM.left, D = ROOM.front - ROOM.back
  const r = rnd(3)
  return paint(W, D, (c) => {
    const tones = ['#7a4c30', '#70452b', '#83553a', '#6b4129']
    for (let y = 0; y < D; y += 7) {
      let x = -Math.floor(r() * 40)
      while (x < W) {
        const len = 28 + Math.floor(r() * 34)
        c.fillStyle = tones[Math.floor(r() * tones.length)]!
        c.fillRect(x, y, len, 7)
        c.fillStyle = '#8f6040'
        c.fillRect(x, y, len, 1)
        c.fillStyle = '#4a2c1c'
        c.fillRect(x + len - 1, y, 1, 7)
        if (r() > 0.4) { c.fillStyle = '#62391f'; c.fillRect(x + 4 + Math.floor(r() * (len - 10)), y + 3, 4, 1) }
        x += len
      }
    }
    const cx = FIRE.x - ROOM.left + 14, cz = CAT.z - ROOM.back + 4, rx = 52, rz = 19
    for (let y = -rz - 2; y <= rz + 2; y++) for (let x = -rx - 3; x <= rx + 3; x++) {
      const d = (x / rx) ** 2 + (y / rz) ** 2
      if (d > 1.08) continue
      let col = '#b8323a'
      if (d > 0.84) col = '#f1e2c2'
      else if (d > 0.74) col = '#8e2229'
      else if ((Math.abs(x) + Math.abs(y) * 2) % 9 === 0) col = '#f1e2c2'
      else if (d < 0.16) col = '#d4a24c'
      c.fillStyle = col
      c.fillRect(cx + x, cz + y, 1, 1)
    }
  })
}

function pictureTexture() {
  return paint(34, 26, (c) => {
    c.fillStyle = '#c9a46a'; c.fillRect(0, 0, 34, 26)
    c.fillStyle = '#26315e'; c.fillRect(2, 2, 30, 22)
    c.fillStyle = '#e8eefc'; c.fillRect(2, 17, 30, 7)
    c.fillStyle = '#2f6b45'
    for (const [x, h] of [[6, 8], [26, 10], [29, 6]] as const) for (let i = 0; i < h; i++) c.fillRect(x - Math.floor(i / 3), 17 - h + i, 1 + 2 * Math.floor(i / 3), 1)
    c.fillStyle = '#7a3a2a'; c.fillRect(13, 12, 9, 6)
    c.fillStyle = '#e8eefc'; c.fillRect(12, 10, 11, 2)
    c.fillStyle = '#ffd060'; c.fillRect(15, 14, 2, 2)
    c.fillStyle = '#fff3c4'; c.fillRect(25, 4, 2, 2)
  })
}

const heart = () => pixelSheet(['.11.11.', '1221111', '1211111', '.11111.', '..111..', '...1...'], { 1: '#ff6b8b', 2: '#ffd6e0' })

// ───────── the room ─────────

export async function buildRoom(): Promise<Room> {
  const [base, logs, flame, flare, tree, star, light, sit, blink, happy, wave, paws, ...giftSheets] = await Promise.all([
    sheet('fire-base'), sheet('fire-logs'), sheet('fire-flame', 12), sheet('fire-flare', 12),
    sheet('tree'), sheet('tree-star'), sheet('tree-light', 5),
    sheet('cat-sit'), sheet('cat-sit-blink'), sheet('cat-sit-happy'), sheet('cat-wave', 2), sheet('cat-paws', 2),
    sheet('gift-0-body'), sheet('gift-0-lid'), sheet('gift-3-body'), sheet('gift-3-lid'),
    sheet('gift-5-body'), sheet('gift-5-lid'), sheet('gift-6-body'), sheet('gift-6-lid'),
    sheet('gift-9-body'), sheet('gift-9-lid'),
  ])
  const anchors = (await (await fetch('/sprites/sprites.json')).json()) as { px: number; anchors: Record<string, number[]> }

  const room = new Group()
  const add = (o: Object3D) => { room.add(o); return o }

  // lights
  const fireLight = new PointLight(0xff8a3a, 300, 340, 1)
  fireLight.position.set(FIRE.x, 18, ROOM.back + 14)
  add(fireLight)
  const treeLight = new PointLight(0xffd27a, 40, 120, 1)
  treeLight.position.set(TREE.x, 60, TREE.z + 18)
  add(treeLight)

  // floor, walls (back wall has a real window onto the valley)
  const W = ROOM.right - ROOM.left, D = ROOM.front - ROOM.back
  const floor = new Mesh(new PlaneGeometry(W, D), new MeshLambertMaterial({ map: floorTexture() }))
  floor.rotation.x = -Math.PI / 2
  floor.position.set((ROOM.left + ROOM.right) / 2, 0.2, (ROOM.back + ROOM.front) / 2)
  add(floor)

  const edge = new MeshLambertMaterial({ color: 0x2a1810 })
  const shape = new Shape()
  shape.moveTo(ROOM.left, 0); shape.lineTo(ROOM.right, 0); shape.lineTo(ROOM.right, ROOM.height); shape.lineTo(ROOM.left, ROOM.height); shape.closePath()
  const hole = new Path()
  hole.moveTo(WIN.x0, WIN.y0); hole.lineTo(WIN.x0, WIN.y1); hole.lineTo(WIN.x1, WIN.y1); hole.lineTo(WIN.x1, WIN.y0); hole.closePath()
  shape.holes.push(hole)
  const backTex = wallTexture(W, ROOM.height)
  backTex.repeat.set(1 / W, 1 / ROOM.height)
  backTex.offset.set(-ROOM.left / W, 0)
  const backWall = new Mesh(new ExtrudeGeometry(shape, { depth: 5, bevelEnabled: false }), [new MeshLambertMaterial({ map: backTex }), edge])
  backWall.position.z = ROOM.back - 5
  add(backWall)

  const leftWall = new Mesh(new BoxGeometry(5, ROOM.height, D + 5), [
    new MeshLambertMaterial({ map: wallTexture(D + 5, ROOM.height) }), edge, edge, edge, edge, edge,
  ])
  leftWall.position.set(ROOM.left - 2.5, ROOM.height / 2, (ROOM.back + ROOM.front) / 2 - 2.5)
  add(leftWall)

  // window frame, sill, candle
  const wood = new MeshLambertMaterial({ color: 0x4a2c1c })
  const bar = (w: number, h: number, d: number, x: number, y: number, z: number) => {
    const m = new Mesh(new BoxGeometry(w, h, d), wood)
    m.position.set(x, y, z)
    add(m)
  }
  const wx = (WIN.x0 + WIN.x1) / 2, wy = (WIN.y0 + WIN.y1) / 2, ww = WIN.x1 - WIN.x0, wh = WIN.y1 - WIN.y0
  bar(ww + 8, 4, 6, wx, WIN.y1 + 2, ROOM.back + 1)
  bar(4, wh, 6, WIN.x0 - 2, wy, ROOM.back + 1)
  bar(4, wh, 6, WIN.x1 + 2, wy, ROOM.back + 1)
  bar(ww + 12, 3, 12, wx, WIN.y0 - 1.5, ROOM.back + 3)
  bar(2, wh, 2, wx, wy, ROOM.back - 2)
  bar(ww, 2, 2, wx, wy, ROOM.back - 2)
  const candle = new Mesh(new BoxGeometry(3, 6, 3), new MeshLambertMaterial({ color: 0xf3e3c3, emissive: 0x402010 }))
  candle.position.set(WIN.x0 + 7, WIN.y0 + 3, ROOM.back + 4)
  add(candle)
  const candleFlame = new Mesh(new PlaneGeometry(1.5, 3), new MeshBasicMaterial({ color: 0xffd060 }))
  candleFlame.position.set(WIN.x0 + 7, WIN.y0 + 7.6, ROOM.back + 5.6)
  add(candleFlame)
  const candleGlow = glowMesh(26, 0xff9a40, 0.35)
  candleGlow.position.set(WIN.x0 + 7, WIN.y0 + 8, ROOM.back + 5.8)
  add(candleGlow)

  // armchair, picture, string lights, books + mug
  const velvet = new MeshLambertMaterial({ color: 0x9e2a32 })
  const velvetDark = new MeshLambertMaterial({ color: 0x7a1e26 })
  const chair = new Group()
  const box = (w: number, h: number, d: number, x: number, y: number, z: number, m: MeshLambertMaterial) => {
    const b = new Mesh(new BoxGeometry(w, h, d), m)
    b.position.set(x, y, z)
    chair.add(b)
  }
  box(30, 9, 26, 0, 8, 0, velvet)
  box(30, 30, 7, 0, 22, -11, velvetDark)
  box(6, 16, 26, -15, 13, 0, velvetDark)
  box(6, 16, 26, 15, 13, 0, velvetDark)
  for (const [x, z] of [[-12, 10], [12, 10], [-12, -10], [12, -10]] as const) box(3, 4, 3, x, 2, z, wood)
  box(22, 4, 18, 0, 14, 2, new MeshLambertMaterial({ color: 0xe9d9b8 }))
  chair.position.set(ROOM.left + 26, 0, ROOM.back + 40)
  chair.rotation.y = 0.9
  add(chair)

  const picture = new Mesh(new BoxGeometry(2, 26, 34), [new MeshLambertMaterial({ map: pictureTexture() }), wood, wood, wood, wood, wood])
  picture.position.set(ROOM.left + 1, 78, ROOM.back + 46)
  add(picture)

  const bulbs: Mesh<PlaneGeometry, MeshBasicMaterial>[] = []
  const bulbColors = [0xffe08a, 0xff6a6a, 0x8cffa8, 0x7cc4ff, 0xffb347]
  for (let i = 0; i <= 12; i++) {
    const u = i / 12
    const x = WIN.x0 - 18 + u * (ww + 36)
    const y = WIN.y1 + 10 - 6 * Math.sin(Math.PI * ((u * 3) % 1))
    const b = new Mesh(new PlaneGeometry(2, 2), new MeshBasicMaterial({ color: bulbColors[i % 5]! }))
    b.position.set(x, y, ROOM.back + 0.6)
    add(b)
    const g = glowMesh(8, bulbColors[i % 5]!, 0.5)
    g.position.set(x, y, ROOM.back + 0.7)
    add(g)
    bulbs.push(g)
  }

  const books = new Group()
  ;([[0x3550b8, 14, 3], [0xd8a03c, 12, 3], [0x3fa05a, 13, 2.5]] as const).forEach(([color, w, h], i) => {
    const b = new Mesh(new BoxGeometry(w, h, 9), new MeshLambertMaterial({ color }))
    b.position.set(i % 2, 1.5 + i * 3, 0)
    b.rotation.y = i * 0.25
    books.add(b)
  })
  const mug = new Mesh(new BoxGeometry(4, 5, 4), new MeshLambertMaterial({ color: 0xf3e3c3 }))
  mug.position.set(10, 2.5, 3)
  books.add(mug)
  books.position.set(FIRE.x + 52, 0, ROOM.back + 30)
  add(books)

  // fireplace
  const fire = new Group()
  fire.position.set(FIRE.x, -5, ROOM.back + 0.2)
  add(fire)
  const fireBase = new Sprite(base)
  fire.add(fireBase.mesh)
  const fireGlow = glowMesh(1, 0xff7a30, 0.5)
  fireGlow.scale.set(150, 110, 1)
  fireGlow.position.set(0, 26, 0.05)
  fire.add(fireGlow)
  const flames = new Sprite(flame)
  flames.mesh.position.set(0, 10, 0.1)
  fire.add(flames.mesh)
  const flares = new Sprite(flare)
  flares.mesh.position.set(0, 10, 0.12)
  flares.mesh.visible = false
  fire.add(flares.mesh)
  const fireLogs = new Sprite(logs)
  fireLogs.mesh.position.z = 0.2
  fire.add(fireLogs.mesh)

  // tree
  const treeGroup = new Group()
  treeGroup.position.set(TREE.x, -7, TREE.z)
  add(treeGroup)
  const treeSprite = new Sprite(tree)
  treeGroup.add(treeSprite.mesh)
  const twinkles: Mesh<PlaneGeometry, MeshBasicMaterial>[] = []
  const lightColors = ['#ffe08a', '#ff6a6a', '#8cffa8', '#7cc4ff', '#ffb347']
  for (const [k, [ax = 0, ay = 0, ci = 0]] of Object.entries(anchors.anchors)) {
    if (!k.startsWith('tree.light')) continue
    const s = new Sprite(light, { center: true })
    s.setFrame(ci)
    const lx = ax / anchors.px - 40, ly = 110 - ay / anchors.px
    s.mesh.position.set(lx, ly, 0.3)
    treeGroup.add(s.mesh)
    const g = glowMesh(9, new Color(lightColors[ci] ?? '#ffe08a'), 0.6)
    g.position.set(lx, ly, 0.35)
    treeGroup.add(g)
    twinkles.push(g)
  }
  const starGlow = glowMesh(40, 0xffd76a, 0.7)
  starGlow.position.set(0, 96, 0.4)
  treeGroup.add(starGlow)
  const starSprite = new Sprite(star, { center: true })
  starSprite.mesh.position.set(0, 96, 0.5)
  treeGroup.add(starSprite.mesh)

  // gifts under the tree (+ one more that arrives on draw day)
  interface Gift { group: Group; body: Sprite; lid: Sprite; lidY: number; open: boolean; t: number; vy: number; spin: number }
  const gifts: Gift[] = []
  const makeGift = (bodySheet: Sheet, lidSheet: Sheet) => {
    const group = new Group()
    const body = new Sprite(bodySheet)
    const lid = new Sprite(lidSheet)
    const lidY = bodySheet.h - 1
    lid.mesh.position.set(0, lidY, 0.05)
    group.add(body.mesh, lid.mesh)
    add(group)
    const g: Gift = { group, body, lid, lidY, open: false, t: 0, vy: 0, spin: 0 }
    gifts.push(g)
    return g
  }
  const slots: [number, number][] = [[-26, 13], [-6, 15], [14, 13], [-14, 6]]
  for (let i = 0; i < 4; i++) {
    const g = makeGift(giftSheets[i * 2]!, giftSheets[i * 2 + 1]!)
    const [gx, gz] = slots[i]!
    g.group.position.set(TREE.x + gx, 0, TREE.z + gz)
  }
  const mission = makeGift(giftSheets[8]!, giftSheets[9]!)
  const missionHome = { x: TREE.x - 44, z: TREE.z + 30 }
  mission.group.visible = false
  const missionGlow = glowMesh(46, 0xffd84a, 0)
  room.add(missionGlow)

  // cat
  const cat = new Group()
  cat.position.set(CAT.x, -3, CAT.z)
  add(cat)
  const catShadow = new Mesh(new CircleGeometry(1, 16), new MeshBasicMaterial({ color: 0x000000, transparent: true, opacity: 0.3, depthWrite: false }))
  catShadow.rotation.x = -Math.PI / 2
  catShadow.scale.set(13, 5, 1)
  catShadow.position.set(CAT.x, 0.5, CAT.z)
  add(catShadow)
  const catSprite = new Sprite(sit)
  catSprite.mesh.scale.x = -1
  cat.add(catSprite.mesh)

  // particles
  const sparks = new Particles(140, 2, true, -30, 0.6)
  const embers = new Particles(40, 2, true, 6, 0.2)
  const confetti = new Particles(160, 2, false, -70, 1.2)
  const puffs = new Particles(120, 2, false, -22, 1.5)
  const trail = new Particles(120, 2, true, -4, 0.8)
  room.add(sparks.points, embers.points, confetti.points, puffs.points, trail.points)
  const hearts: { s: Sprite; t: number; vx: number }[] = []
  const heartSheet = heart()
  for (let i = 0; i < 8; i++) {
    const s = new Sprite(heartSheet, { center: true, opacity: 0 })
    s.mesh.visible = false
    add(s.mesh)
    hearts.push({ s, t: 99, vx: 0 })
  }

  // ───────── reactions (same escalation as the Mac app) ─────────

  const white = new Color(0xffffff), orange = new Color(0xffa040), yellow = new Color(0xffe080), red = new Color(0xff5a30), gold = new Color(0xffd84a)
  const catState = { taps: 0, last: -99, pose: 'sit' as 'sit' | 'happy' | 'wave' | 'paws', until: 0, hop: -9 }
  const fireState = { heat: 0, until: 0, last: -99 }
  const treeState = { shook: -99, amp: 0 }
  let nextBlink = 3, emberAcc = 0
  const missionState = { dropAt: -1, landed: -1, opened: false }

  function petCat(t: number) {
    catState.taps = t - catState.last < 2.5 ? catState.taps + 1 : 1
    catState.last = t
    const n = catState.taps
    catState.pose = n >= 5 ? 'paws' : n >= 3 ? 'wave' : 'happy'
    catState.until = t + (n >= 3 ? 1.8 : 1.1)
    for (let i = 0; i < (n >= 5 ? 4 : 2); i++) {
      const h = hearts.find((x) => x.t > 1.6)
      if (!h) break
      h.t = -i * 0.18
      h.vx = (Math.random() - 0.5) * 8
      h.s.mesh.position.set(CAT.x - 4 + Math.random() * 8, 30, CAT.z + 2)
      h.s.mesh.visible = true
    }
  }

  function stokeFire(t: number) {
    fireState.heat = t - fireState.last < 3 ? Math.min(3, fireState.heat + 1) : 1
    fireState.last = t
    fireState.until = t + 1.6 + fireState.heat * 0.6
    for (let i = 0; i < 10 + fireState.heat * 12; i++) {
      const spread = 10 + fireState.heat * 10
      sparks.spawn(FIRE.x + (Math.random() - 0.5) * 20, 16, ROOM.back + 3, (Math.random() - 0.5) * spread * 2, 30 + Math.random() * (25 + fireState.heat * 18), 4 + Math.random() * (fireState.heat * 9), [orange, yellow, red][i % 3]!, 0.7 + Math.random() * 0.9)
    }
    if (fireState.heat >= 3) { catState.hop = t; catState.pose = 'happy'; catState.until = t + 0.8 }
  }

  function shakeTree(t: number) {
    treeState.amp = t - treeState.shook < 1.2 ? Math.min(0.09, treeState.amp + 0.025) : 0.04
    treeState.shook = t
    for (let i = 0; i < 14 + Math.round(treeState.amp * 300); i++) {
      const y = 20 + Math.random() * 80
      const half = 30 * (1 - (y - 20) / 95)
      puffs.spawn(TREE.x + (Math.random() - 0.5) * 2 * half, y - 7, TREE.z + 4 + Math.random() * 6, (Math.random() - 0.5) * 10, -4 - Math.random() * 6, Math.random() * 4, white, 2.2 + Math.random() * 1.2)
    }
  }

  const palette = [0xe8384a, 0xffd84a, 0x4a8cff, 0x3fa05a, 0xff8ac0, 0xffffff].map((c) => new Color(c))
  function popLid(g: Gift) {
    g.open = true
    g.t = 0
    g.vy = 42
    g.spin = (Math.random() > 0.5 ? 1 : -1) * 5
    const { x, z } = g.group.position
    for (let i = 0; i < 60; i++) {
      confetti.spawn(x, g.lidY + 2, z + 1, (Math.random() - 0.5) * 50, 25 + Math.random() * 45, (Math.random() - 0.2) * 20, palette[i % palette.length]!, 1.6 + Math.random())
    }
  }
  function rewrap(g: Gift) {
    g.open = false
    g.lid.mesh.position.set(0, g.lidY, 0.05)
    g.lid.mesh.rotation.set(0, 0, 0)
    g.lid.mesh.material.opacity = 1
    g.lid.mesh.material.transparent = false
  }

  const fireParts = new Set<Object3D>([fireBase.mesh, flames.mesh, flares.mesh, fireLogs.mesh])
  const api: Room = {
    group: room,
    fireLight,
    tappable: [fireBase.mesh, flames.mesh, flares.mesh, fireLogs.mesh, treeSprite.mesh, catSprite.mesh, ...gifts.flatMap((g) => [g.body.mesh, g.lid.mesh])],

    tap(o, t) {
      if (o === catSprite.mesh) petCat(t)
      else if (o === treeSprite.mesh) shakeTree(t)
      else if (fireParts.has(o)) stokeFire(t)
      else {
        const g = gifts.find((x) => x.body.mesh === o || x.lid.mesh === o)
        if (!g || g.open || g === mission) return
        popLid(g)
        api.onGiftOpened?.(EXAMPLES[Math.floor(Math.random() * EXAMPLES.length)]!)
        setTimeout(() => rewrap(g), 6000)
      }
    },

    dropMission(t) {
      if (missionState.dropAt >= 0) return
      missionState.dropAt = t
      missionState.landed = -1
      missionState.opened = false
      rewrap(mission)
      mission.group.visible = true
    },

    resetMission() {
      missionState.dropAt = -1
      missionState.landed = -1
      missionState.opened = false
      mission.group.visible = false
      missionGlow.material.opacity = 0
      rewrap(mission)
    },

    missionLanded: (t) => missionState.landed >= 0 && t - missionState.landed > 0.9,

    update(t, step, camera) {
      const face = (o: Object3D) => { o.rotation.y = Math.atan2(camera.position.x - o.position.x, camera.position.z - o.position.z) }
      face(treeGroup)
      face(cat)
      for (const g of gifts) face(g.group)

      // fire
      const stoked = t < fireState.until
      const f = Math.floor(t * 10)
      flames.mesh.visible = !stoked
      flares.mesh.visible = stoked
      ;(stoked ? flares : flames).setFrame(f)
      const flick = 0.82 + 0.18 * Math.sin(f * 1.7) * Math.sin(f * 0.61 + 1)
      fireLight.intensity = 300 * flick * (stoked ? 1.3 + 0.15 * fireState.heat : 1)
      fireGlow.material.opacity = (stoked ? 0.7 : 0.48) * flick
      candleFlame.scale.y = 0.85 + 0.15 * Math.sin(f * 2.3)
      candleGlow.material.opacity = 0.3 + 0.06 * Math.sin(f * 1.9)
      emberAcc += step
      if (emberAcc > (stoked ? 0.05 : 0.25)) {
        emberAcc = 0
        embers.spawn(FIRE.x + (Math.random() - 0.5) * 22, 12, ROOM.back + 3, (Math.random() - 0.5) * 6, 10 + Math.random() * 10, 2 + Math.random() * 3, orange, 1 + Math.random())
      }

      // tree
      const ts = t - treeState.shook
      treeGroup.rotation.z = ts < 2.2 ? treeState.amp * Math.exp(-4.2 * ts) * Math.sin(ts * Math.PI * 5.2) : 0
      twinkles.forEach((g, i) => { g.material.opacity = Math.floor(t * 2 + i * 0.7) % 3 === 0 ? 0.25 : 0.65 })
      bulbs.forEach((g, i) => { g.material.opacity = Math.floor(t * 1.5 + i * 0.5) % 4 === 0 ? 0.15 : 0.55 })
      starGlow.material.opacity = 0.55 + 0.15 * Math.sin(t * 2)

      // cat
      if (t > catState.until) catState.pose = 'sit'
      const pose = catState.pose
      if (pose === 'wave') catSprite.show(wave, Math.floor(t * 4))
      else if (pose === 'paws') catSprite.show(paws, Math.floor(t * 4))
      else if (pose === 'happy') catSprite.show(happy)
      else if (t > nextBlink) { catSprite.show(blink); if (t > nextBlink + 0.15) nextBlink = t + 2.5 + Math.random() * 4 }
      else catSprite.show(sit)
      const hopT = t - catState.hop
      cat.position.y = -3 + (hopT < 0.35 ? Math.sin((hopT / 0.35) * Math.PI) * 6 : 0)
      for (const h of hearts) {
        h.t += step
        if (h.t < 0) continue
        if (h.t > 1.6) { h.s.mesh.visible = false; continue }
        h.s.mesh.position.y += 14 * step
        h.s.mesh.position.x += h.vx * step
        h.s.mesh.material.opacity = Math.min(1, 1.6 - h.t)
        face(h.s.mesh)
      }

      // draw day: the mission gift falls from the sky (the roof is open), lands, glows, opens
      if (missionState.dropAt >= 0) {
        const dt = t - missionState.dropAt
        const fall = Math.min(1, dt / 1.6)
        const y = 330 * (1 - fall) ** 2
        const bounce = missionState.landed >= 0 ? Math.max(0, Math.sin(Math.min(1, (t - missionState.landed) / 0.35) * Math.PI) * 5) : 0
        mission.group.position.set(missionHome.x, y + bounce, missionHome.z)
        if (fall < 1) {
          for (let i = 0; i < 3; i++) trail.spawn(missionHome.x + (Math.random() - 0.5) * 10, y + 10, missionHome.z, (Math.random() - 0.5) * 8, 4, 0, gold, 0.8 + Math.random() * 0.6)
        } else if (missionState.landed < 0) {
          missionState.landed = t
          for (let i = 0; i < 40; i++) trail.spawn(missionHome.x, 4, missionHome.z, (Math.random() - 0.5) * 60, 10 + Math.random() * 40, (Math.random() - 0.5) * 30, i % 2 ? gold : white, 1 + Math.random())
        }
        missionGlow.position.set(missionHome.x, 12, missionHome.z - 1)
        missionGlow.material.opacity = missionState.landed >= 0 ? 0.35 + 0.15 * Math.sin(t * 3) : 0
        if (missionState.landed >= 0 && !missionState.opened && t - missionState.landed > 0.7) {
          missionState.opened = true
          popLid(mission)
        }
      }

      for (const g of gifts) {
        if (!g.open) continue
        g.t += step
        if (g.t < 1.4) {
          g.vy -= 90 * step
          g.lid.mesh.position.y = Math.max(0, g.lid.mesh.position.y + g.vy * step)
          g.lid.mesh.position.x += g.spin * 2 * step
          g.lid.mesh.rotation.z += g.spin * step
        }
        g.lid.mesh.material.transparent = true
        g.lid.mesh.material.opacity = Math.max(0, 1 - Math.max(0, g.t - 0.8) * 1.5)
      }

      sparks.update(step)
      embers.update(step)
      confetti.update(step)
      puffs.update(step)
      trail.update(step)
    },
  }
  return api
}

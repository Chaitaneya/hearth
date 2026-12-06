// Outside the cabin: a snowy valley at night with pines, far-off cabins, the moon, stars and the northern
// lights; the cabin's shell (log walls + snowy roof) that opens like a gift box; chimney smoke; snowfall;
// Santa's sleigh; and the Big Fire's wish lanterns rising from every cabin.

import {
  AdditiveBlending, BackSide, BoxGeometry, BufferAttribute, BufferGeometry, Color, ConeGeometry, CylinderGeometry,
  DoubleSide, ExtrudeGeometry, FogExp2, Group, InstancedMesh, Mesh, MeshBasicMaterial, MeshLambertMaterial,
  Matrix4, Object3D, PerspectiveCamera, PlaneGeometry, Points, PointsMaterial, Scene, Shape, ShaderMaterial, SphereGeometry, Vector3,
} from 'three'
import { mergeGeometries } from 'three/addons/utils/BufferGeometryUtils.js'
import { clamp01, glow, glowMesh, paint, Particles, pixelSheet, rnd, Sprite, type Sheet } from './kit'
import { ROOM, FIRE } from './room'

/** Where the pointer (or finger) is, in canvas NDC, and how fast it moves (NDC units per second). */
export interface Hand { x: number; y: number; vx: number; vy: number; active: boolean; burst: boolean }

export interface Outside {
  update(t: number, step: number, camera: PerspectiveCamera, state: { open: number; lanterns: number; sleigh: boolean; hand: Hand }): void
  cabinTappable: Object3D[]
}

// ───────── ground ─────────

export function groundHeight(x: number, z: number) {
  const r = Math.hypot(x, z)
  const hills = clamp01((r - 260) / 1100)
  const n = Math.sin(x * 0.004) * Math.cos(z * 0.005) * 0.6 + Math.sin(x * 0.011 + 1.3) * 0.25 + Math.cos(z * 0.009 + 0.7) * 0.25 + Math.sin((x + z) * 0.002) * 0.5
  const mountains = clamp01((r - 1900) / 900)
  return hills * hills * (70 + 90 * n) + mountains * (420 + 260 * Math.sin(x * 0.0021 + 2) * Math.cos(z * 0.0017))
}

function terrain() {
  const g = new PlaneGeometry(7000, 7000, 160, 160)
  g.rotateX(-Math.PI / 2)
  const pos = g.attributes.position!
  const col = new Float32Array(pos.count * 3)
  const snow = new Color(0xe6ecff), shade = new Color(0xb8c4ec), rock = new Color(0x5a6390)
  for (let i = 0; i < pos.count; i++) {
    const x = pos.getX(i), z = pos.getZ(i)
    const h = groundHeight(x, z)
    pos.setY(i, h)
    const c = h > 520 ? rock.clone().lerp(snow, clamp01((h - 520) / 160)) : snow.clone().lerp(shade, ((Math.sin(x * 0.05) + Math.cos(z * 0.04)) * 0.25 + 0.25))
    col.set([c.r, c.g, c.b], i * 3)
  }
  g.setAttribute('color', new BufferAttribute(col, 3))
  g.computeVertexNormals()
  return new Mesh(g, new MeshLambertMaterial({ vertexColors: true, flatShading: true }))
}

// ───────── pines + far cabins (instanced: one draw call each) ─────────

function colored(geo: BufferGeometry, hex: number) {
  const c = new Color(hex)
  const n = geo.attributes.position!.count
  const arr = new Float32Array(n * 3)
  for (let i = 0; i < n; i++) arr.set([c.r, c.g, c.b], i * 3)
  geo.setAttribute('color', new BufferAttribute(arr, 3))
  return geo.toNonIndexed()
}

function pineGeometry() {
  const parts = [colored(new CylinderGeometry(2.5, 3, 12, 5).translate(0, 6, 0), 0x4a2c1c)]
  ;[[26, 34, 22], [20, 30, 44], [13, 26, 64]].forEach(([r, h, y]) => {
    parts.push(colored(new ConeGeometry(r!, h!, 7).translate(0, y!, 0), 0x1f4a35))
    parts.push(colored(new ConeGeometry(r! * 0.62, h! * 0.42, 7).translate(0, y! + h! * 0.32, 0), 0xeef3ff))
  })
  return mergeGeometries(parts)!
}

function cabinGeometry() {
  const roof = new Shape()
  roof.moveTo(-36, 0); roof.lineTo(36, 0); roof.lineTo(0, 26); roof.closePath()
  return mergeGeometries([
    colored(new BoxGeometry(60, 40, 48).translate(0, 20, 0), 0x5a3524),
    colored(new ExtrudeGeometry(roof, { depth: 56, bevelEnabled: false }).translate(0, 40, -28), 0xeef3ff),
    colored(new BoxGeometry(8, 24, 8).translate(-16, 60, -6), 0x6a3a2a),
  ])!
}

// ───────── sky ─────────

function skyDome() {
  const g = new SphereGeometry(6000, 32, 16)
  const pos = g.attributes.position!
  const col = new Float32Array(pos.count * 3)
  const top = new Color(0x050916), mid = new Color(0x111a44), low = new Color(0x2c2f63)
  for (let i = 0; i < pos.count; i++) {
    const y = pos.getY(i) / 6000
    const c = y > 0.25 ? mid.clone().lerp(top, (y - 0.25) / 0.75) : low.clone().lerp(mid, clamp01((y + 0.05) / 0.3))
    col.set([c.r, c.g, c.b], i * 3)
  }
  g.setAttribute('color', new BufferAttribute(col, 3))
  return new Mesh(g, new MeshBasicMaterial({ vertexColors: true, side: BackSide, fog: false, depthWrite: false }))
}

function stars() {
  const r = rnd(42)
  const n = 700
  const pos = new Float32Array(n * 3), col = new Float32Array(n * 3)
  const tints = [new Color(0xffffff), new Color(0xbcd0ff), new Color(0xfff1c4)]
  for (let i = 0; i < n; i++) {
    const a = r() * Math.PI * 2, el = 0.08 + r() * 1.4
    const d = 5600
    pos.set([Math.cos(a) * Math.cos(el) * d, Math.sin(el) * d, Math.sin(a) * Math.cos(el) * d], i * 3)
    const c = tints[i % 3]!.clone().multiplyScalar(0.5 + r() * 0.5)
    col.set([c.r, c.g, c.b], i * 3)
  }
  const g = new BufferGeometry()
  g.setAttribute('position', new BufferAttribute(pos, 3))
  g.setAttribute('color', new BufferAttribute(col, 3))
  return new Points(g, new PointsMaterial({ size: 1, sizeAttenuation: false, vertexColors: true, fog: false, depthWrite: false }))
}

function moonSheet(): Sheet {
  const rows: string[] = []
  for (let y = 0; y < 24; y++) {
    let row = ''
    for (let x = 0; x < 24; x++) {
      const d = (x - 11.5) ** 2 + (y - 11.5) ** 2
      const crater = (x - 8) ** 2 + (y - 9) ** 2 < 6 || (x - 15) ** 2 + (y - 14) ** 2 < 4 || (x - 13) ** 2 + (y - 6) ** 2 < 2
      row += d > 132 ? '.' : d > 110 ? 'e' : crater ? 'c' : 'm'
    }
    rows.push(row)
  }
  return pixelSheet(rows, { m: '#fff3c4', e: '#f0d99c', c: '#e6cd8a' })
}

const AURORA_VERT = /* glsl */ `
  uniform float uTime;
  varying vec2 vUv;
  void main() {
    vUv = uv;
    vec3 p = position;
    p.z += sin(p.x * 0.0022 + uTime * 0.25) * 260.0 + sin(p.x * 0.0061 - uTime * 0.4) * 90.0;
    p.y += sin(p.x * 0.004 + uTime * 0.2) * 40.0;
    gl_Position = projectionMatrix * modelViewMatrix * vec4(p, 1.0);
  }`
const AURORA_FRAG = /* glsl */ `
  uniform float uTime;
  uniform vec3 uLow;
  uniform vec3 uHigh;
  uniform float uStrength;
  varying vec2 vUv;
  void main() {
    float edge = smoothstep(0.0, 0.08, vUv.y) * pow(1.0 - vUv.y, 1.6);
    float rays = 0.55 + 0.45 * sin(vUv.x * 46.0 + uTime * 0.7 + sin(vUv.x * 9.0 - uTime * 0.25) * 4.0);
    float fade = smoothstep(0.0, 0.18, vUv.x) * smoothstep(1.0, 0.82, vUv.x);
    vec3 col = mix(uLow, uHigh, smoothstep(0.1, 0.9, vUv.y));
    gl_FragColor = vec4(col, edge * rays * fade * uStrength);
  }`

function aurora(low: number, high: number, strength: number) {
  const m = new ShaderMaterial({
    vertexShader: AURORA_VERT, fragmentShader: AURORA_FRAG, transparent: true, depthWrite: false,
    blending: AdditiveBlending, side: DoubleSide, fog: false,
    uniforms: { uTime: { value: 0 }, uLow: { value: new Color(low) }, uHigh: { value: new Color(high) }, uStrength: { value: strength } },
  })
  return new Mesh(new PlaneGeometry(6000, 1100, 120, 8), m)
}

// ───────── the cabin's outside ─────────

function logTexture(w: number, h: number, windows: [number, number, number, number][], door?: [number, number]) {
  const r = rnd(w * 7 + h)
  const draw = (c: CanvasRenderingContext2D, glowOnly: boolean) => {
    if (glowOnly) { c.fillStyle = '#000'; c.fillRect(0, 0, w, h) }
    else {
      for (let y = 0; y < h; y += 8) {
        c.fillStyle = (y / 8) % 2 ? '#6b3f26' : '#74462a'
        c.fillRect(0, y, w, 8)
        c.fillStyle = '#8a5a38'
        c.fillRect(0, y, w, 1)
        c.fillStyle = '#3e2416'
        c.fillRect(0, y + 7, w, 1)
        for (let k = 0; k < w / 30; k++) { c.fillStyle = '#5a3420'; c.fillRect(Math.floor(r() * w), y + 3 + Math.floor(r() * 3), 3 + Math.floor(r() * 5), 1) }
      }
      c.fillStyle = '#eef3ff'                              // snow along the bottom
      for (let x = 0; x < w; x++) c.fillRect(x, h - 3 - Math.round(1.5 + Math.sin(x * 0.3) + Math.sin(x * 0.11)), 1, 5)
    }
    for (const [x, y, ww, hh] of windows) {
      if (!glowOnly) { c.fillStyle = '#3a2116'; c.fillRect(x - 3, y - 3, ww + 6, hh + 6); c.fillStyle = '#eef3ff'; c.fillRect(x - 4, y + hh + 3, ww + 8, 2) }
      c.fillStyle = '#ffcf6a'
      c.fillRect(x, y, ww, hh)
      c.fillStyle = '#ffe9a8'
      c.fillRect(x + 2, y + 2, ww / 2 - 3, hh / 2 - 3)
      c.fillStyle = glowOnly ? '#000' : '#3a2116'
      c.fillRect(x + ww / 2 - 1, y, 2, hh)
      c.fillRect(x, y + hh / 2 - 1, ww, 2)
    }
    if (door) {
      const [dx, dw] = door, dh = 66
      if (!glowOnly) {
        c.fillStyle = '#3a2116'; c.fillRect(dx - 3, h - dh - 3, dw + 6, dh + 3)
        c.fillStyle = '#8e2229'; c.fillRect(dx, h - dh, dw, dh)
        c.fillStyle = '#a8323a'; for (let y = h - dh + 4; y < h - 4; y += 10) c.fillRect(dx + 3, y, dw - 6, 6)
        c.fillStyle = '#ffd84a'; c.fillRect(dx + dw - 7, h - dh / 2, 3, 3)
        // wreath
        const cx = dx + dw / 2, cy = h - dh + 18
        for (let a = 0; a < 40; a++) {
          const ang = (a / 40) * Math.PI * 2
          c.fillStyle = a % 7 === 0 ? '#ff3b3b' : a % 2 ? '#2f7a4a' : '#3fa05a'
          c.fillRect(Math.round(cx + Math.cos(ang) * 8), Math.round(cy + Math.sin(ang) * 8), 2, 2)
        }
        c.fillStyle = '#e5383b'; c.fillRect(cx - 2, cy + 7, 5, 3)
      }
    }
  }
  const map = paint(w, h, (c) => draw(c, false))
  const emissive = paint(w, h, (c) => draw(c, true))
  return { map, emissive }
}

function cabinShell(scene: Scene) {
  const t = 6
  const W = ROOM.right - ROOM.left + 2 * t, H = ROOM.height
  const inner = new MeshLambertMaterial({ color: 0x4a2c1c })

  // front wall: folds down outward like the side of a gift box
  const frontTex = logTexture(W, H, [[34, 54, 34, 30], [W - 92, 54, 34, 30], [W - 50, 54, 26, 30]], [104, 32])
  const front = new Group()
  front.position.set((ROOM.left + ROOM.right) / 2, 0, ROOM.front + t)
  const frontWall = new Mesh(new BoxGeometry(W, H, t), [inner, inner, inner, inner,
    new MeshLambertMaterial({ map: frontTex.map, emissiveMap: frontTex.emissive, emissive: 0xffffff }), inner])
  frontWall.position.set(0, H / 2, -t / 2)
  front.add(frontWall)
  const porch = new PointLightLike(front, 104 - W / 2 + 32 + 10, 70, 4)
  scene.add(front)

  // right wall: folds down outward too
  const D = ROOM.front - ROOM.back + t
  const rightTex = logTexture(D, H, [[D / 2 - 20, 54, 40, 30]])
  const right = new Group()
  right.position.set(ROOM.right + t, 0, (ROOM.back + ROOM.front) / 2 + t / 2)
  const rightWall = new Mesh(new BoxGeometry(t, H, D), [
    new MeshLambertMaterial({ map: rightTex.map, emissiveMap: rightTex.emissive, emissive: 0xffffff }), inner, inner, inner, inner, inner])
  rightWall.position.set(-t / 2, H / 2, 0)
  right.add(rightWall)
  scene.add(right)

  // outer skins for the left and back walls (log cabin outside, wallpaper inside)
  const leftTex = logTexture(D + t, H, [])
  const leftSkin = new Mesh(new PlaneGeometry(D + t, H), new MeshLambertMaterial({ map: leftTex.map }))
  leftSkin.rotation.y = -Math.PI / 2
  leftSkin.position.set(ROOM.left - 5.2, H / 2, (ROOM.back + ROOM.front) / 2)
  scene.add(leftSkin)

  // chimney (outside the back wall, above the fireplace)
  const brick = paint(16, 16, (c) => {
    c.fillStyle = '#8a3a2e'; c.fillRect(0, 0, 16, 16)
    c.fillStyle = '#5a2620'
    for (let y = 0; y < 16; y += 4) { c.fillRect(0, y, 16, 1); for (let x = (y / 4) % 2 ? 0 : 4; x < 16; x += 8) c.fillRect(x, y, 1, 4) }
  }, true)
  brick.repeat.set(2, 12)
  const chimney = new Mesh(new BoxGeometry(26, 200, 18), new MeshLambertMaterial({ map: brick }))
  chimney.position.set(FIRE.x, 100, ROOM.back - 14)
  scene.add(chimney)
  const chimneyCap = new Mesh(new BoxGeometry(32, 5, 24), new MeshLambertMaterial({ color: 0xeef3ff }))
  chimneyCap.position.set(FIRE.x, 202, ROOM.back - 14)
  scene.add(chimneyCap)

  // roof: two snowy slopes (ridge runs front to back) + gables front and back; lifts off like a lid
  const roof = new Group()
  const ridgeY = 60, over = 12
  const halfW = W / 2 + over
  const zF = ROOM.front + t + over, zB = ROOM.back - 5 - over
  const zR = (zF + zB) / 2
  const slopeLen = Math.hypot(halfW, ridgeY)
  const angle = Math.atan2(ridgeY, halfW)
  const snowTop = new MeshLambertMaterial({ color: 0xeef3ff, emissive: 0x262c4a })
  const shingle = new MeshLambertMaterial({ color: 0x5a2a22 })
  for (const side of [1, -1]) {
    const slope = new Mesh(new BoxGeometry(slopeLen, 6, zF - zB), [shingle, shingle, snowTop, shingle, shingle, shingle])
    slope.position.set(side * halfW / 2, ridgeY / 2, zR)
    slope.rotation.z = -side * angle
    roof.add(slope)
  }
  const gable = new Shape()
  gable.moveTo(-W / 2, 0); gable.lineTo(W / 2, 0); gable.lineTo(0, ridgeY); gable.closePath()
  const gableTex = logTexture(W, ridgeY, [[W / 2 - 12, 22, 24, 18]])
  gableTex.map.repeat.set(1 / W, 1 / ridgeY); gableTex.map.offset.set(0.5, 0)
  gableTex.emissive.repeat.set(1 / W, 1 / ridgeY); gableTex.emissive.offset.set(0.5, 0)
  for (const z of [ROOM.front + t - 1, ROOM.back - 4]) {
    const gm = new Mesh(new ExtrudeGeometry(gable, { depth: 4, bevelEnabled: false }), [
      new MeshLambertMaterial({ map: gableTex.map, emissiveMap: gableTex.emissive, emissive: 0xffffff }), inner])
    gm.position.set(0, 0, z - 2)
    roof.add(gm)
  }
  roof.position.set((ROOM.left + ROOM.right) / 2, H, 0)
  scene.add(roof)

  return {
    chimneyTop: new Vector3(FIRE.x, 206, ROOM.back - 14),
    setOpen(k: number) {
      const e = k * k * (3 - 2 * k)
      front.rotation.x = (Math.PI / 2) * clamp01(e * 1.15)
      right.rotation.z = -(Math.PI / 2) * clamp01(e * 1.15 - 0.1)
      roof.position.y = H + 320 * e
      roof.rotation.x = -0.25 * e
      roof.visible = e < 0.98
      porch.glow.visible = e < 0.5
    },
    porch,
  }
}

/** A warm porch lamp: glow sprite + tiny bulb (no extra real light, keeps it cheap). */
class PointLightLike {
  glow: Mesh
  constructor(parent: Object3D, x: number, y: number, z: number) {
    const bulb = new Mesh(new BoxGeometry(4, 6, 4), new MeshBasicMaterial({ color: 0xffd27a }))
    bulb.position.set(x, y, z)
    parent.add(bulb)
    this.glow = glowMesh(60, 0xffa040, 0.55)
    this.glow.position.set(x, y, z + 2)
    parent.add(this.glow)
  }
}

// ───────── build ─────────

export function buildOutside(scene: Scene, sleighSheet: Sheet, lanternSheet: Sheet): Outside {
  const r = rnd(5)
  scene.fog = new FogExp2(0x1c2350, 0.00034)
  scene.add(skyDome(), stars(), terrain())

  // moon + glow, far behind the valley
  const moonPos = new Vector3(-900, 1500, -4200)
  const moon = new Sprite(moonSheet(), { center: true })
  moon.mesh.material.fog = false
  moon.mesh.scale.setScalar(16)
  moon.mesh.position.copy(moonPos)
  const moonGlow = glowMesh(1, 0xfff1c4, 0.35)
  moonGlow.material.fog = false
  moonGlow.scale.setScalar(1400)
  moonGlow.position.copy(moonPos).add(new Vector3(0, 0, -10))
  scene.add(moonGlow, moon.mesh)

  // northern lights: two curtains
  const auroraA = aurora(0x2dffa0, 0x7a5cff, 0.55)
  auroraA.position.set(-300, 1300, -3600)
  const auroraB = aurora(0x40e0ff, 0xff5cc8, 0.35)
  auroraB.position.set(600, 1500, -4100)
  auroraB.rotation.y = -0.25
  scene.add(auroraA, auroraB)

  // pines
  const pine = new InstancedMesh(pineGeometry(), new MeshLambertMaterial({ vertexColors: true, flatShading: true }), 260)
  const o = new Object3D()
  let n = 0
  while (n < 260) {
    const a = r() * Math.PI * 2, d = 230 + r() ** 0.7 * 2100
    const x = Math.cos(a) * d, z = Math.sin(a) * d
    if (z > 120 && x > -260 && x < 700 && z < 1900) continue            // keep the camera's way in clear
    o.position.set(x, groundHeight(x, z) - 2, z)
    o.scale.setScalar(0.9 + r() * 1.6)
    o.rotation.y = r() * 6
    o.updateMatrix()
    pine.setMatrixAt(n++, o.matrix)
  }
  scene.add(pine)

  // far cabins with lit windows (each also sends up wish lanterns)
  const homes: Vector3[] = []
  const cabins = new InstancedMesh(cabinGeometry(), new MeshLambertMaterial({ vertexColors: true, flatShading: true }), 18)
  const windows = new InstancedMesh(new PlaneGeometry(14, 12), new MeshBasicMaterial({ color: 0xffc860 }), 18)
  const winGlow = new InstancedMesh(new PlaneGeometry(70, 70), new MeshBasicMaterial({ map: glow(), color: 0xffa040, transparent: true, opacity: 0.4, blending: AdditiveBlending, depthWrite: false }), 18)
  for (let i = 0; i < 18; i++) {
    const a = -Math.PI * 0.95 + r() * Math.PI * 1.1, d = 520 + r() * 1300
    const x = Math.cos(a) * d, z = Math.sin(a) * d - 200
    const y = groundHeight(x, z)
    const rot = (r() - 0.5) * 0.8
    homes.push(new Vector3(x, y, z))
    o.position.set(x, y - 2, z); o.rotation.set(0, rot, 0); o.scale.setScalar(1); o.updateMatrix()
    cabins.setMatrixAt(i, o.matrix)
    o.position.set(x + Math.sin(rot) * 24.5 + Math.cos(rot) * 12, y + 18, z + Math.cos(rot) * 24.5 - Math.sin(rot) * 12); o.updateMatrix()
    windows.setMatrixAt(i, o.matrix)
    o.position.z += Math.cos(rot) * 1; o.updateMatrix()
    winGlow.setMatrixAt(i, o.matrix)
  }
  scene.add(cabins, windows, winGlow)

  // the main cabin's outside
  const shell = cabinShell(scene)

  // snow: 1100 little bodies with their own velocity. Gravity, gusty wind and turbulence move them; your
  // pointer (or finger) shoves them aside and drags them along; a tap on empty sky sends them swirling.
  // (attenuated points: near flakes are chunky, far ones are single pixels)
  const SN = 1500
  const snowPos = new Float32Array(SN * 3)
  const snowVel = new Float32Array(SN * 3)
  const fallSpeed = new Float32Array(SN)
  for (let i = 0; i < SN; i++) {
    snowPos.set([(r() - 0.5) * 900, r() * 600, (r() - 0.5) * 900], i * 3)
    fallSpeed[i] = 14 + r() * 22
    snowVel[i * 3 + 1] = -fallSpeed[i]!
  }
  const viewProj = new Matrix4()
  const snowGeo = new BufferGeometry()
  snowGeo.setAttribute('position', new BufferAttribute(snowPos, 3))
  const snow = new Points(snowGeo, new PointsMaterial({ color: 0xffffff, size: 2.4, sizeAttenuation: true, transparent: true, opacity: 0.9, depthWrite: false }))
  snow.frustumCulled = false
  scene.add(snow)

  // chimney smoke
  const smoke: { m: Mesh<PlaneGeometry, MeshBasicMaterial>; t: number; life: number }[] = []
  for (let i = 0; i < 14; i++) {
    const m = new Mesh(new PlaneGeometry(1, 1), new MeshBasicMaterial({ map: glow(), color: 0x9aa3c8, transparent: true, opacity: 0, depthWrite: false }))
    scene.add(m)
    smoke.push({ m, t: i * 0.45, life: 6.3 })
  }

  // Santa's sleigh in the sky, with a gold trail
  const sleigh = new Sprite(sleighSheet, { center: true })
  sleigh.mesh.material.fog = false
  sleigh.mesh.scale.setScalar(5)
  sleigh.mesh.visible = false
  scene.add(sleigh.mesh)
  const trail = new Particles(400, 2, true, -6, 0.3)
  ;(trail.points.material as PointsMaterial).fog = false
  scene.add(trail.points)
  const gold = new Color(0xffd84a), pale = new Color(0xfff3c4)
  let sleighAt = -1

  // wish lanterns (the Big Fire)
  const LN = 70
  const lanterns: { s: Sprite; g: Mesh<PlaneGeometry, MeshBasicMaterial>; home: Vector3; y: number; speed: number; phase: number }[] = []
  for (let i = 0; i < LN; i++) {
    const s = new Sprite(lanternSheet, { center: true, opacity: 0 })
    s.mesh.scale.setScalar(2.2)
    const g = glowMesh(46, 0xff9a40, 0)
    const home = i < 10 ? new Vector3((r() - 0.5) * 160, 120, (r() - 0.5) * 120) : homes[i % homes.length]!.clone().add(new Vector3((r() - 0.5) * 120, 30, (r() - 0.5) * 120))
    scene.add(g, s.mesh)
    lanterns.push({ s, g, home, y: r() * 900, speed: 14 + r() * 16, phase: r() * 6 })
  }

  return {
    cabinTappable: [],
    update(t, step, camera, state) {
      shell.setOpen(state.open)
      const aT = t
      ;(auroraA.material as ShaderMaterial).uniforms.uTime!.value = aT
      ;(auroraB.material as ShaderMaterial).uniforms.uTime!.value = aT + 40

      // snow physics. The flakes live in a box around the camera and wrap, so it's always snowing around you.
      // the box sits a little ahead of the camera, so the flakes are where you're looking
      const mwA = camera.matrixWorld.elements
      const cx = camera.position.x - mwA[8]! * 320, cy = camera.position.y - mwA[9]! * 320, cz = camera.position.z - mwA[10]! * 320
      const wrap = (v: number, c: number, half: number) => c - half + ((((v - c + half) % (2 * half)) + 2 * half) % (2 * half))
      const vp = viewProj.multiplyMatrices(camera.projectionMatrix, camera.matrixWorldInverse).elements
      const mw = camera.matrixWorld.elements                       // camera right = (0,1,2), up = (4,5,6)
      const tanH = Math.tan((camera.fov * Math.PI) / 360), asp = camera.aspect
      const gustX = 10 * Math.sin(t * 0.13) + 7 * Math.sin(t * 0.37 + 1), gustZ = 6 * Math.cos(t * 0.11)
      const relax = 1 - Math.exp(-step * 1.1)
      const hand = state.hand
      const R = 0.17, RB = 0.42                                    // pointer reach / tap reach, in screen heights
      for (let i = 0; i < SN; i++) {
        const k = i * 3
        let x = snowPos[k]!, y = snowPos[k + 1]!, z = snowPos[k + 2]!
        let vx = snowVel[k]!, vy = snowVel[k + 1]!, vz = snowVel[k + 2]!
        // wind, a little turbulence, and gravity's terminal speed: impulses fade back into the drift
        vx += (gustX + Math.sin(t * 0.9 + i * 1.7) * 7 - vx) * relax
        vz += (gustZ + Math.cos(t * 0.7 + i) * 5 - vz) * relax
        vy += (-fallSpeed[i]! - vy) * relax
        if (hand.active) {
          const w = vp[3]! * x + vp[7]! * y + vp[11]! * z + vp[15]!
          if (w > 8) {
            const nx = (vp[0]! * x + vp[4]! * y + vp[8]! * z + vp[12]!) / w
            const ny = (vp[1]! * x + vp[5]! * y + vp[9]! * z + vp[13]!) / w
            const dx = (nx - hand.x) * asp, dy = ny - hand.y
            const d = Math.hypot(dx, dy)
            const reach = hand.burst ? RB : R
            if (d < reach) {
              const f = 1 - d / reach, ff = f * f
              const s = w * tanH                                   // world units per screen-height unit at this depth
              const ux = dx / (d + 1e-4), uy = dy / (d + 1e-4)
              let pushX = 0, pushY = 0
              if (hand.burst) { pushX = ux * 150 * f; pushY = uy * 150 * f + 30 * f }
              else {
                // carried along by the pointer's motion, plus a soft push out from under it
                pushX = (hand.vx * asp * s * 0.5 - (vx * mw[0]! + vy * mw[1]! + vz * mw[2]!)) * ff * 0.35 + ux * 26 * ff
                pushY = (hand.vy * s * 0.5 - (vx * mw[4]! + vy * mw[5]! + vz * mw[6]!)) * ff * 0.35 + uy * 26 * ff
              }
              vx += mw[0]! * pushX + mw[4]! * pushY
              vy += mw[1]! * pushX + mw[5]! * pushY
              vz += mw[2]! * pushX + mw[6]! * pushY
            }
          }
        }
        x += vx * step; y += vy * step; z += vz * step
        snowPos[k] = wrap(x, cx, 450)
        snowPos[k + 1] = wrap(y, cy, 300)
        snowPos[k + 2] = wrap(z, cz, 450)
        snowVel[k] = vx; snowVel[k + 1] = vy; snowVel[k + 2] = vz
      }
      hand.burst = false
      snowGeo.attributes.position!.needsUpdate = true

      // smoke: soft puffs that grow and drift
      for (const p of smoke) {
        p.t += step
        if (p.t > p.life) p.t -= p.life
        const u = p.t / p.life
        p.m.position.set(shell.chimneyTop.x + u * 70 + Math.sin(t * 0.6 + p.life * u * 3) * 8, shell.chimneyTop.y + u * 220, shell.chimneyTop.z - u * 30)
        p.m.scale.setScalar(16 + u * 70)
        p.m.material.opacity = 0.32 * Math.sin(Math.PI * u) * (1 - state.open * 0.7)
        p.m.lookAt(camera.position)
      }

      // sleigh: across the sky, in front of the moon
      if (state.sleigh && sleighAt < 0) sleighAt = t
      if (sleighAt >= 0) {
        const st = t - sleighAt
        const u = st / 9
        if (u >= 1) { sleighAt = -1; sleigh.mesh.visible = false }
        else {
          sleigh.mesh.visible = true
          const x = -1900 + 3600 * u, y = 1050 + 260 * Math.sin(u * Math.PI) + 18 * Math.sin(st * 4)
          sleigh.mesh.position.set(x, y, -2200)
          sleigh.setFrame(Math.floor(st * 6))
          sleigh.mesh.lookAt(camera.position)
          for (let i = 0; i < 4; i++) trail.spawn(x - 160 + (Math.random() - 0.5) * 30, y - 20 + (Math.random() - 0.5) * 30, -2200, -30 + Math.random() * 20, -10, 0, i % 3 ? gold : pale, 1.2 + Math.random() * 1.4)
        }
      }
      trail.update(step, -1e9)

      // lanterns rise from every cabin while the Big Fire chapter is on screen
      for (const l of lanterns) {
        l.y += l.speed * step
        if (l.y > 1000) l.y = 0
        const x = l.home.x + Math.sin(t * 0.4 + l.phase) * 30 + l.y * 0.15, z = l.home.z - l.y * 0.2
        const y = l.home.y + l.y
        const a = state.lanterns * clamp01(l.y / 80) * clamp01((1000 - l.y) / 200)
        l.s.mesh.position.set(x, y, z)
        l.s.mesh.material.opacity = a
        l.s.mesh.visible = a > 0.01
        l.s.mesh.lookAt(camera.position)
        l.g.position.set(x, y, z)
        l.g.material.opacity = 0.45 * a
        l.g.visible = a > 0.01
        l.g.lookAt(camera.position)
      }
    },
  }
}

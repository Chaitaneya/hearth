// Small toolkit shared by the 3D world: pixel sprites, painted textures and particle pools.
// 1 world unit = 1 art pixel of the Mac app's sprites.

import {
  AdditiveBlending, BufferAttribute, BufferGeometry, CanvasTexture, Color, Mesh, MeshBasicMaterial, NearestFilter,
  NormalBlending, PlaneGeometry, Points, PointsMaterial, RepeatWrapping, SRGBColorSpace, Vector2,
} from 'three'

export interface Sheet { canvas: HTMLCanvasElement; data: Uint8ClampedArray; frames: number; w: number; h: number }

export async function sheet(name: string, frames = 1): Promise<Sheet> {
  const img = new Image()
  img.src = `/sprites/${name}.png`
  await img.decode()
  const canvas = document.createElement('canvas')
  canvas.width = img.width
  canvas.height = img.height
  const ctx = canvas.getContext('2d', { willReadFrequently: true })!
  ctx.drawImage(img, 0, 0)
  return { canvas, data: ctx.getImageData(0, 0, img.width, img.height).data, frames, w: img.width / frames, h: img.height }
}

/** A sheet painted in code (rows of characters → colours). */
export function pixelSheet(rows: string[], palette: Record<string, string>): Sheet {
  const w = rows[0]!.length, h = rows.length
  const canvas = document.createElement('canvas')
  canvas.width = w
  canvas.height = h
  const c = canvas.getContext('2d')!
  rows.forEach((row, y) => [...row].forEach((ch, x) => {
    const col = palette[ch]
    if (!col) return
    c.fillStyle = col
    c.fillRect(x, y, 1, 1)
  }))
  return { canvas, data: c.getImageData(0, 0, w, h).data, frames: 1, w, h }
}

export function texture(source: HTMLCanvasElement, frames = 1, repeat = false): CanvasTexture {
  const t = new CanvasTexture(source)
  t.magFilter = NearestFilter
  t.minFilter = NearestFilter
  t.generateMipmaps = false
  t.colorSpace = SRGBColorSpace
  t.repeat.set(1 / frames, 1)
  if (repeat) t.wrapS = t.wrapT = RepeatWrapping
  return t
}

export function paint(w: number, h: number, draw: (c: CanvasRenderingContext2D) => void, repeat = false) {
  const canvas = document.createElement('canvas')
  canvas.width = w
  canvas.height = h
  const c = canvas.getContext('2d')!
  c.imageSmoothingEnabled = false
  draw(c)
  return texture(canvas, 1, repeat)
}

/** Tiny deterministic random, so the world looks the same on every visit. */
export function rnd(seed: number) {
  let s = seed >>> 0
  return () => ((s = (s * 1664525 + 1013904223) >>> 0) / 2 ** 32)
}

export const clamp01 = (x: number) => Math.min(1, Math.max(0, x))
export const smooth = (a: number, b: number, x: number) => {
  const t = clamp01((x - a) / (b - a))
  return t * t * (3 - 2 * t)
}

/** A flat pixel-art cut-out standing on its bottom edge. Swaps sheets/frames, and knows its painted pixels. */
export class Sprite {
  readonly mesh: Mesh<PlaneGeometry, MeshBasicMaterial>
  private textures = new Map<Sheet, CanvasTexture>()
  private current: Sheet
  frame = 0

  constructor(s: Sheet, opts: { center?: boolean; opacity?: number; additive?: boolean } = {}) {
    const g = new PlaneGeometry(s.w, s.h)
    if (!opts.center) g.translate(0, s.h / 2, 0)
    const transparent = opts.opacity !== undefined || !!opts.additive
    this.current = s
    this.mesh = new Mesh(g, new MeshBasicMaterial({
      map: this.tex(s), alphaTest: transparent ? 0.01 : 0.5, transparent, opacity: opts.opacity ?? 1,
      depthWrite: !transparent, blending: opts.additive ? AdditiveBlending : NormalBlending,
    }))
    this.mesh.userData.sprite = this
  }

  private tex(s: Sheet) {
    let t = this.textures.get(s)
    if (!t) this.textures.set(s, (t = texture(s.canvas, s.frames)))
    return t
  }

  show(s: Sheet, frame = 0) {
    if (s !== this.current) {
      this.current = s
      this.mesh.material.map = this.tex(s)
    }
    this.setFrame(frame)
  }

  setFrame(f: number) {
    this.frame = f % this.current.frames
    this.mesh.material.map!.offset.x = this.frame / this.current.frames
  }

  /** True if a tap landed on a painted pixel, not the transparent part of the rectangle. */
  opaqueAt(uv: Vector2) {
    const s = this.current
    const x = Math.min(s.w - 1, Math.floor(uv.x * s.w)) + this.frame * s.w
    const y = Math.min(s.h - 1, Math.floor((1 - uv.y) * s.h))
    return (s.data[(y * s.canvas.width + x) * 4 + 3] ?? 0) > 40
  }
}

let glowTex: CanvasTexture | null = null
/** Soft round glow (white; tint it with the material colour). */
export function glow(): CanvasTexture {
  if (glowTex) return glowTex
  const canvas = document.createElement('canvas')
  canvas.width = canvas.height = 64
  const c = canvas.getContext('2d')!
  const g = c.createRadialGradient(32, 32, 0, 32, 32, 32)
  g.addColorStop(0, 'rgba(255,255,255,1)')
  g.addColorStop(0.35, 'rgba(255,255,255,0.45)')
  g.addColorStop(1, 'rgba(255,255,255,0)')
  c.fillStyle = g
  c.fillRect(0, 0, 64, 64)
  glowTex = new CanvasTexture(canvas)
  glowTex.colorSpace = SRGBColorSpace
  return glowTex
}

export function glowMesh(size: number, color: number | Color, opacity: number) {
  return new Mesh(new PlaneGeometry(size, size), new MeshBasicMaterial({
    map: glow(), color, transparent: true, opacity, blending: AdditiveBlending, depthWrite: false,
  }))
}

/** A pool of square pixel particles (sparks, embers, confetti, snow puffs, trails). */
export class Particles {
  readonly points: Points
  private pos: Float32Array
  private col: Float32Array
  private vel: Float32Array
  private life: Float32Array
  private next = 0

  constructor(private max: number, size: number, additive: boolean, private gravity = 0, private drag = 0, attenuate = false) {
    this.pos = new Float32Array(max * 3).fill(-99999)
    this.col = new Float32Array(max * 3)
    this.vel = new Float32Array(max * 3)
    this.life = new Float32Array(max)
    const g = new BufferGeometry()
    g.setAttribute('position', new BufferAttribute(this.pos, 3))
    g.setAttribute('color', new BufferAttribute(this.col, 3))
    this.points = new Points(g, new PointsMaterial({
      size, sizeAttenuation: attenuate, vertexColors: true, transparent: true, depthWrite: false,
      blending: additive ? AdditiveBlending : NormalBlending,
    }))
    this.points.frustumCulled = false
  }

  spawn(x: number, y: number, z: number, vx: number, vy: number, vz: number, color: Color, life: number) {
    const i = this.next
    this.next = (this.next + 1) % this.max
    this.pos.set([x, y, z], i * 3)
    this.vel.set([vx, vy, vz], i * 3)
    this.col.set([color.r, color.g, color.b], i * 3)
    this.life[i] = life
  }

  update(dt: number, floor = 0.5) {
    for (let i = 0; i < this.max; i++) {
      if (this.life[i]! <= 0) continue
      this.life[i]! -= dt
      const k = i * 3
      if (this.life[i]! <= 0) { this.pos[k + 1] = -99999; continue }
      this.vel[k + 1]! += this.gravity * dt
      const d = 1 - this.drag * dt
      this.vel[k]! *= d; this.vel[k + 1]! *= d; this.vel[k + 2]! *= d
      this.pos[k]! += this.vel[k]! * dt
      this.pos[k + 1]! += this.vel[k + 1]! * dt
      this.pos[k + 2]! += this.vel[k + 2]! * dt
      if (this.gravity < 0 && this.pos[k + 1]! < floor) { this.pos[k + 1] = floor; this.vel[k] = this.vel[k + 1] = this.vel[k + 2] = 0 }
    }
    this.points.geometry.attributes.position!.needsUpdate = true
    this.points.geometry.attributes.color!.needsUpdate = true
  }
}

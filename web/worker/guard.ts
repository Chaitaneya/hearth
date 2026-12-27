// The AI safety check for the Big Fire: Llama Guard 3 on Cloudflare Workers AI. Free (10,000 "neurons" a day; a wish
// takes about 9); past that it answers with an error, never a bill, and wishes wait for the next day.
// It only ever says yes when the model clearly said "safe". Anything else is a no, or no answer at all.
import type { Config } from './env'

const MODEL = '@cf/meta/llama-guard-3-8b'
const PATIENCE = 9000

/** null: couldn't ask, or couldn't make sense of the answer (try again later). `code`: Llama Guard's category, like S11. */
export type Verdict = { ok: true } | { ok: false; code: string | null } | null

export interface Wish { id: string; name: string; place: string; wish: string; note: string | null }

export function readVerdict(answer: unknown): Verdict {
  const r = (answer as { response?: unknown } | null)?.response
  if (typeof r !== 'string') return null
  const t = r.trim().toLowerCase()
  if (t === 'safe') return { ok: true }
  if (!t.startsWith('unsafe')) return null
  return { ok: false, code: /\bs\d{1,2}\b/.exec(t)?.[0]?.toUpperCase() ?? null }
}

export async function guard(cfg: Config, w: Wish): Promise<Verdict> {
  const content = [`My name is ${w.name}.`, `My wish: ${w.wish}`, w.note ? `A note for you: ${w.note}` : ''].filter(Boolean).join('\n')
  const body = { messages: [{ role: 'user' as const, content }], max_tokens: 24, temperature: 0 }
  let timer: ReturnType<typeof setTimeout> | null = null
  try {
    const late = new Promise<never>((_, no) => { timer = setTimeout(() => no(new Error('too slow')), PATIENCE) })
    const ask = cfg.guardUrl
      ? fetch(cfg.guardUrl, { method: 'POST', body: JSON.stringify(body) }).then((r) => { if (!r.ok) throw new Error(`answered ${r.status}`); return r.json() })
      : cfg.ai ? cfg.ai.run(MODEL, body) : Promise.reject(new Error('no AI binding'))
    const v = readVerdict(await Promise.race([ask, late]))
    if (!v) console.warn('the AI check gave an answer that makes no sense')
    return v
  } catch (e) {
    console.warn('the AI check didn’t answer:', e instanceof Error ? e.message : e)
    return null
  } finally {
    if (timer !== null) clearTimeout(timer)
  }
}

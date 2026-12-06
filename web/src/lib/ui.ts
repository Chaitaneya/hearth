// Tiny DOM helpers shared by every page.

type Attrs = Record<string, string | number | boolean | null | undefined | ((e: Event) => void)>
type Child = Node | string | null | undefined | false

/** h('button', { class: 'btn', onclick: fn }, 'Label') */
export function h<K extends keyof HTMLElementTagNameMap>(tag: K, attrs: Attrs = {}, ...children: Child[]): HTMLElementTagNameMap[K] {
  const el = document.createElement(tag)
  for (const [k, v] of Object.entries(attrs)) {
    if (v == null || v === false) continue
    if (typeof v === 'function') el.addEventListener(k.replace(/^on/, ''), v)
    else if (v === true) el.setAttribute(k, '')
    else el.setAttribute(k, String(v))
  }
  for (const c of children) if (c) el.append(c)
  return el
}

export function toast(text: string, ms = 2600) {
  const t = h('div', { class: 'toast', role: 'status' }, text)
  document.body.append(t)
  setTimeout(() => t.remove(), ms)
}

/** Tap the cat: it waves for a moment, like in the app. */
export function wireCat() {
  for (const cat of document.querySelectorAll<HTMLButtonElement>('.cat')) {
    let timer = 0
    cat.addEventListener('click', () => {
      cat.classList.add('cat--wave')
      clearTimeout(timer)
      timer = window.setTimeout(() => cat.classList.remove('cat--wave'), 1600)
    })
  }
}

/** r***@company.com — enough to recognise, not enough to read over a shoulder. */
export function maskEmail(email: string) {
  const [user = '', domain = ''] = email.split('@')
  return `${user.slice(0, 1)}***@${domain}`
}

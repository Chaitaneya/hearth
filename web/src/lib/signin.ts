// Sign-in, the cat's way: one question at a time. Google first (sends no email);
// a 6-digit code by email for everyone else (codes, not links: work email scanners "click" links).
import { api, ApiError, sayError, type Me } from './api'
import { EMAIL_CODES, signInReady, TURNSTILE_SITE_KEY } from './config'
import { h, maskEmail } from './ui'

export interface SignedIn {
  me: Me
  token: string
}

type AuthModule = typeof import('./auth')
type Done = (s: SignedIn) => void

/** Renders sign-in into `box` and resolves once the person is signed in and has a name. */
export function signIn(box: HTMLElement): Promise<SignedIn> {
  return new Promise((done) => void begin(box, done))
}

async function begin(box: HTMLElement, done: Done) {
  if (!signInReady) {
    box.replaceChildren(say("Sign-in isn't connected yet. Add the Supabase keys to web/.env (see plan/11-accounts-setup.md)."))
    return
  }
  // A Google round trip can come back with an error in the address bar; read it before it's tidied away.
  const googleError = new URL(location.href).searchParams.get('error_description')
  box.replaceChildren(h('p', { class: 'quiet' }, 'Checking whether you’re signed in…'))

  const a = await import('./auth')
  const session = await a.currentSession().catch(() => null)
  if (session) return finish(box, a, session.access_token, done)
  choose(box, a, done, googleError ? 'Google sign-in didn’t finish. Try again, or use an email code.' : undefined)
}

function choose(box: HTMLElement, a: AuthModule, done: Done, error?: string) {
  const google = h('button', { class: 'btn btn--google btn--block', type: 'button' }, googleMark(), 'Continue with Google')
  google.addEventListener('click', async () => {
    google.setAttribute('disabled', '')
    google.lastChild!.textContent = 'Opening Google…'
    const { error } = await a.googleSignIn()
    if (error) choose(box, a, done, 'Couldn’t open Google sign-in. Try again in a moment.')
  })
  const other = EMAIL_CODES
    ? [
        h('p', { class: 'or' }, 'or'),
        h('button', { class: 'btn btn--paper btn--block', type: 'button', onclick: () => emailStep(box, a, done) }, 'Get a code by email'),
      ]
    : [
        h('p', { class: 'hint' },
          'Any Google account works, including one made with your work email. No Google account? ',
          h('a', { href: 'https://accounts.google.com/signup', target: '_blank', rel: 'noopener' }, 'Make one with your current email'),
          ', then come back here.'),
      ]
  box.replaceChildren(h('div', { class: 'stack' }, google, ...other), ...(error ? [say(error)] : []))
}

function emailStep(box: HTMLElement, a: AuthModule, done: Done, prefill = '') {
  const input = h('input', {
    class: 'input', id: 'email', type: 'email', name: 'email', autocomplete: 'email', required: true,
    inputmode: 'email', placeholder: 'you@company.com', value: prefill,
  })
  const captchaBox = h('div', { class: 'turnstile' })
  const send = h('button', { class: 'btn btn--block', type: 'submit' }, 'Send me a code')
  const msg = h('div', { 'aria-live': 'polite' })
  const captcha = mountCaptcha(captchaBox)

  const form = h('form', { class: 'stack', novalidate: true },
    h('label', { class: 'field', for: 'email' }, h('span', { class: 'field__label' }, 'Your email'), input),
    h('p', { class: 'hint' }, 'I’ll send you a 6-digit code. No password needed.'),
    captchaBox,
    send,
    msg,
    h('div', { class: 'row' }, h('button', { class: 'btn btn--link', type: 'button', onclick: () => choose(box, a, done) }, 'Use Google instead')),
  )
  form.addEventListener('submit', async (e) => {
    e.preventDefault()
    const email = input.value.trim().toLowerCase()
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(email)) {
      msg.replaceChildren(say('That email address doesn’t look right. Check it and try again.'))
      input.focus()
      return
    }
    send.setAttribute('disabled', '')
    send.textContent = 'Sending…'
    msg.replaceChildren()
    const token = await captcha.token()
    const { error } = await a.sendCode(email, token)
    captcha.reset()
    if (error) {
      send.removeAttribute('disabled')
      send.textContent = 'Send me a code'
      msg.replaceChildren(say(authError(error)))
      return
    }
    codeStep(box, a, done, email)
  })
  box.replaceChildren(form)
  input.focus()
}

function codeStep(box: HTMLElement, a: AuthModule, done: Done, email: string) {
  const input = h('input', {
    class: 'input input--code', id: 'code', name: 'code', autocomplete: 'one-time-code', inputmode: 'numeric',
    pattern: '[0-9]{6}', maxlength: 6, required: true, placeholder: '••••••', 'aria-describedby': 'code-hint',
  })
  const go = h('button', { class: 'btn btn--block', type: 'submit' }, 'Sign in')
  const msg = h('div', { 'aria-live': 'polite' })
  const resend = h('button', { class: 'btn btn--link', type: 'button', disabled: true }, 'Send a new code')

  // A new code after a minute (keeps the free daily email allowance for everyone).
  let wait = 60
  const tick = () => {
    resend.textContent = wait > 0 ? `Send a new code (${wait}s)` : 'Send a new code'
    if (wait-- > 0) setTimeout(tick, 1000)
    else resend.removeAttribute('disabled')
  }
  tick()
  resend.addEventListener('click', () => emailStep(box, a, done, email))

  const form = h('form', { class: 'stack', novalidate: true },
    h('label', { class: 'field', for: 'code' }, h('span', { class: 'field__label' }, `Code sent to ${maskEmail(email)}`), input),
    h('p', { class: 'hint', id: 'code-hint' }, 'Check your inbox (and spam). The code works for 10 minutes.'),
    go,
    msg,
    h('div', { class: 'row' },
      resend,
      h('button', { class: 'btn btn--link', type: 'button', onclick: () => emailStep(box, a, done, email) }, 'Use a different email'),
    ),
  )
  const submit = async () => {
    const code = input.value.replace(/\D/g, '')
    if (code.length !== 6) {
      msg.replaceChildren(say('The code has 6 digits. Check your email and type all of them.'))
      return
    }
    go.setAttribute('disabled', '')
    go.textContent = 'Checking…'
    const { data, error } = await a.verifyCode(email, code)
    if (error || !data.session) {
      go.removeAttribute('disabled')
      go.textContent = 'Sign in'
      msg.replaceChildren(say(error ? authError(error) : 'That code didn’t work. Check the digits, or get a new code.'))
      input.select()
      return
    }
    finish(box, a, data.session.access_token, done)
  }
  input.addEventListener('input', () => {
    input.value = input.value.replace(/\D/g, '').slice(0, 6)
    if (input.value.length === 6) void submit()
  })
  form.addEventListener('submit', (e) => {
    e.preventDefault()
    void submit()
  })
  box.replaceChildren(form)
  input.focus()
}

async function finish(box: HTMLElement, a: AuthModule, token: string, done: Done) {
  box.replaceChildren(h('p', { class: 'quiet' }, 'Signing you in…'))
  let me: Me
  try {
    me = await api<Me>('/me', { token })
  } catch (e) {
    if (e instanceof ApiError && e.code === 'signed_out') {
      await a.signOut()
      return choose(box, a, done, 'Your sign-in expired. Sign in again to continue.')
    }
    const retry = h('button', { class: 'btn btn--paper', type: 'button', onclick: () => finish(box, a, token, done) }, 'Try again')
    box.replaceChildren(say(sayError(e)), h('div', { class: 'row' }, retry))
    return
  }
  if (me.blocked) {
    box.replaceChildren(say('This account is paused and can’t join circles or the Big Fire.'))
    return
  }
  if (!me.name) return nameStep(box, a, token, me, done)
  showWho(box, a, me)
  done({ me, token })
}

function nameStep(box: HTMLElement, a: AuthModule, token: string, me: Me, done: Done) {
  const input = h('input', {
    class: 'input', id: 'name', name: 'name', autocomplete: 'given-name', maxlength: 40, required: true, placeholder: 'Riya',
  })
  const save = h('button', { class: 'btn btn--block', type: 'submit' }, 'Save my name')
  const msg = h('div', { 'aria-live': 'polite' })
  const form = h('form', { class: 'stack', novalidate: true },
    h('label', { class: 'field', for: 'name' }, h('span', { class: 'field__label' }, 'What should people call you?'), input),
    h('p', { class: 'hint' }, 'Your first name is perfect. Your Secret Santa sees it.'),
    save,
    msg,
  )
  form.addEventListener('submit', async (e) => {
    e.preventDefault()
    save.setAttribute('disabled', '')
    try {
      const r = await api<{ name: string }>('/me/name', { token, body: { name: input.value } })
      me.name = r.name
      showWho(box, a, me)
      done({ me, token })
    } catch (err) {
      save.removeAttribute('disabled')
      msg.replaceChildren(say(sayError(err)))
    }
  })
  box.replaceChildren(form)
  input.focus()
}

function showWho(box: HTMLElement, a: AuthModule, me: Me) {
  const out = h('button', { class: 'btn btn--link', type: 'button' }, 'Not you?')
  out.addEventListener('click', async () => {
    await a.signOut()
    location.reload()
  })
  box.replaceChildren(
    h('p', { class: 'who' }, h('span', {}, 'Signed in as'), h('strong', {}, me.name ?? ''), h('span', {}, maskEmail(me.email)), out),
  )
}

// ───────── helpers ─────────

function say(text: string) {
  return h('p', { class: 'say', role: 'alert' }, text)
}

function authError(error: { status?: number; code?: string; message?: string }): string {
  switch (error.code) {
    case 'over_email_send_rate_limit':
    case 'over_request_rate_limit':
      return 'Too many codes were asked for just now. Wait a minute, then try again.'
    case 'captcha_failed':
      return 'The quick robot check didn’t go through. Try again.'
    case 'email_address_invalid':
    case 'validation_failed':
      return 'That email address doesn’t look right. Check it and try again.'
    case 'otp_expired':
      return 'That code is wrong or has expired. Check the digits, or get a new code.'
    case 'signup_disabled':
      return 'New sign-ups are paused right now. Try again later.'
  }
  if (error.status === 429) return 'Too many tries just now. Wait a minute, then try again.'
  return 'Couldn’t reach sign-in right now. Try again in a minute.'
}

function googleMark() {
  const s = h('span', { 'aria-hidden': 'true' })
  s.innerHTML =
    '<svg width="18" height="18" viewBox="0 0 48 48"><path fill="#EA4335" d="M24 9.5c3.5 0 6.6 1.2 9.1 3.6l6.8-6.8C35.8 2.4 30.3 0 24 0 14.6 0 6.6 5.4 2.6 13.2l7.9 6.2C12.4 13.7 17.7 9.5 24 9.5z"/><path fill="#4285F4" d="M46.1 24.6c0-1.6-.1-3.1-.4-4.6H24v9h12.4c-.5 2.9-2.2 5.3-4.6 6.9l7.4 5.7c4.3-4 6.9-9.9 6.9-17z"/><path fill="#FBBC05" d="M10.5 28.6c-.5-1.4-.8-3-.8-4.6s.3-3.2.8-4.6l-7.9-6.2C.9 16.5 0 20.1 0 24s.9 7.5 2.6 10.8l7.9-6.2z"/><path fill="#34A853" d="M24 48c6.5 0 11.9-2.1 15.9-5.8l-7.4-5.7c-2.1 1.4-4.8 2.3-8.5 2.3-6.3 0-11.6-4.2-13.5-10l-7.9 6.2C6.6 42.6 14.6 48 24 48z"/></svg>'
  return s
}

// Cloudflare Turnstile: free bot check, usually invisible. Supabase checks the token before sending a code.
interface TurnstileApi {
  render(el: HTMLElement, opts: Record<string, unknown>): string
  reset(id: string): void
}
declare global {
  interface Window { turnstile?: TurnstileApi }
}
let turnstileLoad: Promise<void> | null = null

function mountCaptcha(el: HTMLElement) {
  if (!TURNSTILE_SITE_KEY) return { token: async () => undefined, reset() {} }
  let current: string | null = null
  let waiters: ((t: string | undefined) => void)[] = []
  let id = ''
  turnstileLoad ??= new Promise<void>((resolve, reject) => {
    const s = document.createElement('script')
    s.src = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit'
    s.async = true
    s.onload = () => resolve()
    s.onerror = () => reject(new Error('turnstile'))
    document.head.append(s)
  })
  turnstileLoad
    .then(() => {
      id = window.turnstile!.render(el, {
        sitekey: TURNSTILE_SITE_KEY,
        theme: 'light',
        size: 'flexible',
        appearance: 'interaction-only',
        callback: (t: string) => {
          current = t
          waiters.forEach((w) => w(t))
          waiters = []
        },
        'expired-callback': () => (current = null),
      })
    })
    .catch(() => {
      waiters.forEach((w) => w(undefined))
      waiters = []
    })
  return {
    token: () =>
      current
        ? Promise.resolve(current)
        : new Promise<string | undefined>((resolve) => {
            waiters.push(resolve)
            setTimeout(() => resolve(undefined), 15000)
          }),
    reset() {
      current = null
      if (id) window.turnstile?.reset(id)
    },
  }
}

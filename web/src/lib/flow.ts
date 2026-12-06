// Shared shape of the sign-in pages: the cat asks you to sign in, then the page's own next step.
import { signIn, type SignedIn } from './signin'
import { h } from './ui'

export async function signedIn(): Promise<SignedIn> {
  return signIn(document.getElementById('signin')!)
}

/** Replace what the cat says (title + lead) once we know more. */
export function catSays(title: string, lead?: string) {
  document.getElementById('title')!.textContent = title
  const p = document.getElementById('lead')!
  if (lead === undefined) p.remove()
  else p.textContent = lead
}

export function next(...nodes: (Node | string | null | undefined | false)[]) {
  document.getElementById('next')!.replaceChildren(...nodes.filter((n): n is Node | string => !!n))
}

export const soon = (text: string) => h('p', { class: 'say say--ok' }, text)

/** Bring the cat's card back into view when a new screen replaces the old one. */
export function toTop() {
  const card = document.querySelector('.bubble')
  if (card && card.getBoundingClientRect().top < 0) card.scrollIntoView({ block: 'start', behavior: 'smooth' })
}

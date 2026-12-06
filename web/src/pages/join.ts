import '../main'
import { catSays, next, signedIn, soon } from '../lib/flow'
import { h } from '../lib/ui'

// /join/ember-otter-4821
const code = decodeURIComponent(location.pathname.split('/')[2] ?? '').toLowerCase()
if (!/^[a-z]{3,10}-[a-z]{3,10}-[0-9]{4}$/.test(code)) {
  catSays('This invite link looks broken.', 'Ask whoever sent it to copy the whole link again, or for a fresh one.')
  next(h('p', {}, h('a', { class: 'btn btn--paper', href: '/' }, 'Back to the fire')))
} else {
  document.getElementById('lead')!.after(h('p', { class: 'quiet' }, `Invite code: ${code}`))
  const { me } = await signedIn()
  catSays(`Welcome, ${me.name}!`, 'Next you’ll write your wish and, if you like, add a wishlist link and your socials for your Secret Santa.')
  next(soon('Joining a circle is being built and opens here soon. Keep this link.'))
}

import '../main'
import { catSays, next, signedIn, soon } from '../lib/flow'

// /manage/<circle id>
const id = location.pathname.split('/')[2] ?? ''
const { me } = await signedIn()
const circle = me.circles.find((c) => c.id === id && c.organizer)
if (!circle) {
  catSays('This isn’t one of your circles.', 'Only the person who started a circle can manage it. Check you’re signed in with the same account.')
} else {
  catSays(circle.name, undefined)
  next(soon('Lighting the fire, removing people and changing dates open here soon.'))
}

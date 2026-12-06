import '../main'
import { catSays, next, signedIn } from '../lib/flow'
import { h } from '../lib/ui'

const { me } = await signedIn()
if (me.circles.length === 0) {
  catSays('You’re not in a circle yet.', 'Open the invite link someone sent you to join one.')
} else {
  catSays(`Hi ${me.name}!`, 'On draw day, a gift appears here for each circle. Open it to see who you’re Secret Santa for.')
  const fmt = new Intl.DateTimeFormat(undefined, { weekday: 'short', day: 'numeric', month: 'short' })
  next(h('ul', {}, ...me.circles.map((c) =>
    h('li', {}, h('strong', {}, c.name), ` · draw ${fmt.format(new Date(c.draw_at))} · exchange ${fmt.format(new Date(c.exchange_at))}`))))
}

import '../main'
import { catSays, next, signedIn, soon } from '../lib/flow'

const { me } = await signedIn()
if (me.bigfire) {
  catSays(`Your wish is by the fire, ${me.name}.`, 'It’s on its way to someone’s tree.')
} else {
  catSays(`Hi ${me.name}! What would make you smile this Christmas?`, 'Next: your first name, your city or country, and your wish.')
  next(soon('The Big Fire opens here soon.'))
}

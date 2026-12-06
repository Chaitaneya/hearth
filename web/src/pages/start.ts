import '../main'
import { catSays, next, signedIn, soon } from '../lib/flow'

const { me } = await signedIn()
catSays(`Hi ${me.name}! Let’s start a circle.`, 'Next I’ll ask for its name, the exchange day, a budget and how many gifts each person gives.')
next(soon('Circle setup is being built and opens here soon.'))

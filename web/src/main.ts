import './styles/main.css'
import { mountSnow2d } from './lib/snow2d'
import { wireCat } from './lib/ui'

wireCat()
if (!document.body.classList.contains('home')) mountSnow2d()

import '../main'
import { INSTALL_COMMAND } from '../lib/config'
import { toast } from '../lib/ui'

document.getElementById('install')!.textContent = INSTALL_COMMAND
document.getElementById('copy')!.addEventListener('click', async () => {
  try {
    await navigator.clipboard.writeText(INSTALL_COMMAND)
    toast('Copied. Paste it into Terminal.')
  } catch {
    toast('Select the line and copy it by hand.')
  }
})

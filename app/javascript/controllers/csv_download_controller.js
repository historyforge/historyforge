import { Controller } from 'stimulus'

export default class extends Controller {
  static targets = ['token', 'error', 'button']
  static values = { siteKey: String, action: String }

  async verify(event) {
    event.preventDefault()
    if (this.buttonTarget.disabled) return

    this.buttonTarget.disabled = true
    this.errorTarget.hidden = true
    try {
      const captcha = window.grecaptcha
      await new Promise(resolve => captcha.ready(resolve))
      const token = await captcha.execute(this.siteKeyValue, { action: this.actionValue })
      this.tokenTarget.value = token
      this.element.submit()
    } catch {
      this.errorTarget.hidden = false
    } finally {
      this.buttonTarget.disabled = false
    }
  }
}

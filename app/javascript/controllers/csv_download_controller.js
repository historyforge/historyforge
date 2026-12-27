import { Controller } from 'stimulus'

export default class extends Controller {
  static targets = ['button', 'error', 'status', 'statusCookie']

  connect() {
    if (this.started) return

    this.started = true
    this.element.requestSubmit()
    this.buttonTarget.disabled = true
    this.statusTarget.textContent = 'We are preparing your download.'
    this.waitForDownload()
  }

  disconnect() {
    window.clearInterval(this.statusTimer)
  }

  waitForDownload() {
    const cookie = this.statusCookieTarget.value
    const deadline = Date.now() + 120000
    this.statusTimer = window.setInterval(() => {
      const ready = document.cookie.split('; ').includes(`${cookie}=ready`)
      if (!ready && Date.now() < deadline) return

      window.clearInterval(this.statusTimer)
      if (ready) {
        document.cookie = `${cookie}=; Max-Age=0; Path=/; SameSite=Strict`
        this.statusTarget.textContent = 'Your download has started.'
      } else {
        this.statusTarget.textContent = ''
        this.errorTarget.hidden = false
      }
    }, 250)
  }
}

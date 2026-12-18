import { Controller } from 'stimulus'

let pendingRecaptcha

async function loadRecaptcha(siteKey) {
  if (!window.grecaptcha?.execute) {
    pendingRecaptcha ||= new Promise((resolve, reject) => {
      const script = document.createElement('script')
      script.src = `https://www.google.com/recaptcha/api.js?render=${encodeURIComponent(siteKey)}`
      script.onload = resolve
      script.onerror = () => {
        script.remove()
        pendingRecaptcha = undefined
        reject(new Error('Could not load reCAPTCHA'))
      }
      document.head.append(script)
    })
    await pendingRecaptcha
  }
  const captcha = window.grecaptcha
  await new Promise(resolve => captcha.ready(resolve))
  return captcha
}

export default class extends Controller {
  static targets = ['token', 'error', 'status', 'statusCookie']

  connect() {
    if (this.started) return

    this.started = true
    this.startDownload()
  }

  disconnect() {
    window.clearInterval(this.statusTimer)
  }

  async startDownload() {
    const siteKey = this.data.get('site-key')
    try {
      const captcha = await loadRecaptcha(siteKey)
      if (!this.element.isConnected) return

      const token = await captcha.execute(siteKey, { action: this.data.get('action') })
      if (!this.element.isConnected) return

      this.tokenTarget.value = token
      this.element.submit()
      this.waitForDownload()
    } catch {
      if (this.element.isConnected) this.showError()
    }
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
        this.showError()
      }
    }, 250)
  }

  showError() {
    this.statusTarget.hidden = true
    this.errorTarget.hidden = false
  }
}

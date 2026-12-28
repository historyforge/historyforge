import { Application, Controller } from 'stimulus'
import CsvDownloadController from './controllers/csv_download_controller'

class HumanCheckController extends Controller {
  static targets = ['token', 'status', 'error', 'message']

  async connect() {
    const siteKey = this.data.get('site-key')
    try {
      if (!window.grecaptcha?.execute) {
        await new Promise((resolve, reject) => {
          const script = document.createElement('script')
          script.src = `https://www.google.com/recaptcha/api.js?render=${encodeURIComponent(siteKey)}`
          script.onload = resolve
          script.onerror = reject
          document.head.appendChild(script)
        })
      }
      const captcha = window.grecaptcha
      await new Promise(resolve => captcha.ready(resolve))
      const token = await captcha.execute(siteKey, { action: this.data.get('action') })
      if (!this.element.isConnected) return
      this.tokenTarget.value = token
      await this.submitCheck()
    } catch (error) {
      console.error('Browser verification failed', error)
      this.showError()
    }
  }

  async submitCheck() {
    // A native POST would add a history entry for the challenge. Submit the
    // same form (including its CSRF token) and replace it with the cleared GET.
    const response = await fetch(this.element.action, {
      method: 'POST',
      body: new FormData(this.element),
      headers: { 'X-Requested-With': 'XMLHttpRequest' },
      redirect: 'error'
    })
    const result = await response.json()
    if (!this.element.isConnected) return
    if (response.ok && typeof result.destination === 'string') {
      const destination = new URL(result.destination, window.location.origin)
      if (destination.origin !== window.location.origin) throw new Error('Unexpected verification destination')
      window.location.replace(destination.href)
    } else if (!response.ok && typeof result.error === 'string') {
      this.messageTarget.textContent = result.error
      this.showError()
    } else {
      throw new Error(`Unexpected verification response (HTTP ${response.status})`)
    }
  }

  showError() {
    this.statusTarget.hidden = true
    this.errorTarget.hidden = false
  }
}

const application = Application.start()
application.register('human-check', HumanCheckController)
application.register('csv-download', CsvDownloadController)

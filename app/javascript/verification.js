import { Application, Controller } from 'stimulus'
import CsvDownloadController from './controllers/csv_download_controller'

class HumanCheckController extends Controller {
  static targets = ['token', 'status', 'error']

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
      this.element.requestSubmit()
    } catch {
      this.statusTarget.hidden = true
      this.errorTarget.hidden = false
    }
  }
}

const application = Application.start()
application.register('human-check', HumanCheckController)
application.register('csv-download', CsvDownloadController)

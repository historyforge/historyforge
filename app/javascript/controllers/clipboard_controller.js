import { Controller } from 'stimulus'

export default class extends Controller {
  static targets = ['source', 'status', 'accessDate']

  connect() {
    // Resolve the reader's access date even when the record HTML was cached.
    if (this.hasAccessDateTarget) {
      this.accessDateTarget.textContent = new Intl.DateTimeFormat('en-US', { dateStyle: 'long' }).format(new Date())
    }
  }

  async copyLink(event) {
    event.preventDefault()
    const url = event.currentTarget.href
    try {
      await navigator.clipboard.writeText(url)
      this.statusTarget.textContent = 'Summary link copied.'
    } catch {
      window.prompt('Copy this summary link:', url)
    }
  }

  async copy() {
    try {
      await navigator.clipboard.writeText(this.sourceTarget.value)
      this.statusTarget.textContent = 'Prompt copied.'
    } catch {
      this.sourceTarget.focus()
      this.sourceTarget.select()
      this.statusTarget.textContent = 'Prompt selected. Use your keyboard to copy it.'
    }
  }

  async copyCitation() {
    const source = this.sourceTarget
    const text = source.textContent.trim()
    try {
      await this.writeCitation(source.innerHTML, text)
      this.statusTarget.textContent = 'Citation copied.'
    } catch {
      const range = document.createRange()
      range.selectNodeContents(source)
      const selection = window.getSelection()
      selection.removeAllRanges()
      selection.addRange(range)
      this.statusTarget.textContent = 'Citation selected. Use your keyboard to copy it.'
    }
  }

  async writeCitation(html, text) {
    if (typeof ClipboardItem !== 'undefined' && navigator.clipboard?.write) {
      try {
        await navigator.clipboard.write([new ClipboardItem({
          'text/html': new Blob([html], { type: 'text/html' }),
          'text/plain': new Blob([text], { type: 'text/plain' })
        })])
        return
      } catch {
        // Clipboard implementations may only allow plain text.
      }
    }
    await navigator.clipboard.writeText(text)
  }
}

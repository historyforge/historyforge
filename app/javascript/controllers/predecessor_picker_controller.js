import { Controller } from 'stimulus'

export default class extends Controller {
  static targets = ['search', 'suggestions', 'selected', 'selectionTemplate', 'transitionType', 'yearLabel']

  connect() {
    this.localityField = this.element.closest('form').elements.namedItem('building[locality_id]')
    this.localityChanged = () => {
      const hasSuggestions = this.suggestionsTarget.querySelector('button')
      this.suggestionsTarget.hidden = !hasSuggestions || this.localityField.value !== this.element.dataset.suggestionLocality
    }
    this.localityChanged()
    this.updateSuggestions()
    this.localityField.addEventListener('change', this.localityChanged)
  }

  disconnect() {
    this.localityField.removeEventListener('change', this.localityChanged)
  }

  select({ detail }) {
    this.add(detail.id, detail.name)
    this.searchTarget.value = ''
  }

  selectSuggestion({ currentTarget }) {
    this.add(currentTarget.dataset.buildingId, currentTarget.textContent.trim())
  }

  updateSuggestions() {
    const selectedIds = Array.from(this.selectedTarget.children, item => item.dataset.predecessorId)
    this.suggestionsTarget.querySelectorAll('button').forEach(button => {
      button.disabled = selectedIds.includes(button.dataset.buildingId)
    })
  }

  add(id, label) {
    id = String(id)
    if (Array.from(this.selectedTarget.children).some(item => item.dataset.predecessorId === id)) return

    const item = this.selectionTemplateTarget.content.firstElementChild.cloneNode(true)
    item.dataset.predecessorId = id
    item.querySelector('[data-predecessor-label]').textContent = label
    item.querySelector('input').value = id
    item.querySelector('button').setAttribute('aria-label', `Remove ${label}`)
    this.selectedTarget.append(item)
    this.updateSuggestions()
  }

  remove({ currentTarget }) {
    currentTarget.closest('[data-predecessor-id]').remove()
    this.updateSuggestions()
  }

  updateYearLabel() {
    this.yearLabelTarget.textContent = this.yearLabelTarget.dataset[this.transitionTypeTarget.value]
  }
}

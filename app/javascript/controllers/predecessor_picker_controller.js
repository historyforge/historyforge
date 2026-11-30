import { Controller } from 'stimulus'

export default class extends Controller {
  static targets = ['search', 'suggestions', 'selected', 'selectionTemplate', 'transitionType', 'yearLabel']

  connect() {
    this.localityField = this.element.closest('form').elements.namedItem('building[locality_id]')
    this.localityChanged = () => { this.suggestionsTarget.options.length = 1 }
    if (this.localityField.value !== this.element.dataset.suggestionLocality) this.localityChanged()
    this.localityField.addEventListener('change', this.localityChanged)
  }

  disconnect() {
    this.localityField.removeEventListener('change', this.localityChanged)
  }

  select({ detail }) {
    this.add(detail.id, detail.name)
    this.searchTarget.value = ''
  }

  selectSuggestion() {
    const option = this.suggestionsTarget.selectedOptions[0]
    if (option?.value) this.add(option.value, option.text)
    this.suggestionsTarget.selectedIndex = 0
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
  }

  remove({ currentTarget }) {
    currentTarget.closest('[data-predecessor-id]').remove()
  }

  updateYearLabel() {
    this.yearLabelTarget.textContent = this.yearLabelTarget.dataset[this.transitionTypeTarget.value]
  }
}

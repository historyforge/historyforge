import { Controller } from 'stimulus'

export default class extends Controller {
  static targets = [
    'search', 'selected', 'selectionTemplate', 'transitionType', 'typeChoice', 'addressStep', 'addressLabel',
    'yearStep', 'yearLabel', 'year', 'dialog', 'summary', 'summaryType', 'summaryAddresses', 'summaryYear'
  ]

  connect() {
    this.updateSteps()
    if (this.element.hasAttribute('data-open-on-connect')) {
      this.element.removeAttribute('data-open-on-connect')
      this.open()
    }
  }

  open() {
    this.dialogTarget.showModal()
  }

  chooseType({ currentTarget }) {
    this.transitionTypeTarget.value = currentTarget.dataset.type
    this.updateSteps()
  }

  done() {
    this.dialogTarget.close()
  }

  preventSubmit(event) {
    if (event.key === 'Enter' && event.target.matches('input')) event.preventDefault()
  }

  select({ detail }) {
    this.add(detail.id, detail.name)
    this.searchTarget.value = ''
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
    this.updateSteps()
  }

  remove({ currentTarget }) {
    currentTarget.closest('[data-predecessor-id]').remove()
    this.updateSteps()
  }

  updateSummary() {
    const addresses = Array.from(this.selectedTarget.querySelectorAll('[data-predecessor-label]'), item => item.textContent.trim())
    const hasAddresses = addresses.length > 0
    const combined = this.transitionTypeTarget.value === 'combination'
    this.summaryTarget.hidden = !hasAddresses
    this.summaryTypeTarget.textContent = combined ? 'Combined from' : 'Split off from'
    this.summaryAddressesTarget.textContent = addresses.join(' · ')
    const year = this.yearTarget.value
    this.summaryYearTarget.textContent = year ? `${this.yearLabelTarget.textContent} ${year}` : 'Year unknown'
  }

  updateSteps() {
    const type = this.transitionTypeTarget.value
    const ids = Array.from(this.selectedTarget.children, item => item.dataset.predecessorId)
    this.searchTarget.dataset.autocompleteExcludedIds = JSON.stringify(ids)
    this.typeChoiceTargets.forEach(button => {
      const selected = button.dataset.type === type
      button.setAttribute('aria-pressed', String(selected))
      button.classList.toggle('btn-primary', selected)
      button.classList.toggle('btn-outline-primary', !selected)
    })
    this.addressStepTarget.hidden = !type
    this.yearStepTarget.hidden = ids.length === 0
    if (type) {
      this.addressLabelTarget.textContent = this.addressLabelTarget.dataset[type]
      this.yearLabelTarget.textContent = this.yearLabelTarget.dataset[type]
    }
    this.updateSummary()
  }
}

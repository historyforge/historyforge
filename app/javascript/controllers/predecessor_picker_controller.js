import { Controller } from 'stimulus'

export default class extends Controller {
  static targets = [
    'search', 'selected', 'selectionTemplate', 'splitParentId',
    'yearStep', 'yearLabel', 'year', 'dialog', 'summary', 'summaryType', 'summaryAddresses', 'summaryYear'
  ]

  connect() {
    this.updateSteps()
  }

  open() {
    this.yearAtOpen = this.yearTarget.value
    this.dialogTarget.showModal()
  }

  done() {
    if (this.yearTarget.reportValidity()) this.dialogTarget.close()
  }

  discardInvalidYear() {
    if (this.yearTarget.validity.valid) return

    this.yearTarget.value = this.yearAtOpen
    this.updateSummary()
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
    const memberInput = item.querySelector('input')
    if (memberInput) memberInput.value = id
    if (this.hasSplitParentIdTarget) this.selectedTarget.replaceChildren()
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
    const combined = this.element.dataset.transitionType === 'combination'
    this.summaryTarget.hidden = !hasAddresses
    this.summaryTypeTarget.textContent = combined ? 'Combined from' : 'Split off from'
    this.summaryAddressesTarget.textContent = addresses.join(' · ')
    const year = this.yearTarget.value
    this.summaryYearTarget.textContent = year ? `${this.yearLabelTarget.textContent} ${year}` : 'Year unknown'
  }

  updateSteps() {
    const ids = Array.from(this.selectedTarget.children, item => item.dataset.predecessorId)
    if (this.hasSplitParentIdTarget) this.splitParentIdTarget.value = ids[0] || ''
    this.searchTarget.dataset.autocompleteExcludedIds = JSON.stringify(ids)
    this.yearStepTarget.hidden = ids.length === 0
    if (ids.length === 0) this.yearTarget.value = ''
    this.updateSummary()
  }
}

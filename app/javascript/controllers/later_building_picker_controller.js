import { Controller } from 'stimulus'

export default class extends Controller {
  static targets = [
    'dialog', 'search', 'year', 'yearStep', 'doneButton', 'removeButton', 'recordButton',
    'destinationInput', 'yearInput', 'summary', 'summaryAddress', 'summaryYear', 'editButton', 'savedLink'
  ]

  open() {
    this.pickedAddress = this.summaryAddressTarget.dataset.address || ''
    this.pickedId = this.pickedAddress ? this.destinationInputTarget.value : ''
    this.searchTarget.value = this.pickedAddress
    this.yearTarget.value = this.pickedId ? this.yearInputTarget.value : ''
    this.removeButtonTarget.hidden = !this.pickedId
    this.updateDialog()
    this.dialogTarget.showModal()
  }

  cancel() {
    this.dialogTarget.close()
  }

  preventSubmit(event) {
    if (event.key === 'Enter' && event.target.matches('input')) event.preventDefault()
  }

  clear() {
    this.pickedId = ''
    this.updateDialog()
  }

  select({ detail }) {
    this.pickedId = String(detail.id)
    this.pickedAddress = detail.name
    this.updateDialog()
  }

  done() {
    if (this.pickedId && this.yearTarget.reportValidity()) this.stage(this.pickedId, this.pickedAddress, this.yearTarget.value)
  }

  remove() {
    this.stage('', '', '')
  }

  updateDialog() {
    this.yearStepTarget.hidden = !this.pickedId
    this.doneButtonTarget.disabled = !this.pickedId
  }

  stage(id, address, year) {
    this.destinationInputTarget.disabled = false
    this.yearInputTarget.disabled = false
    this.destinationInputTarget.value = id
    this.yearInputTarget.value = year
    this.summaryAddressTarget.dataset.address = address
    this.summaryAddressTarget.textContent = id ? `Combined into ${address}` : ''
    if (this.hasSavedLinkTarget) {
      const { buildingId, year: savedYear } = this.savedLinkTarget.dataset
      this.savedLinkTarget.hidden = id !== buildingId || year !== savedYear
    }
    this.summaryYearTarget.textContent = year ? ` · First year recorded as one dwelling: ${year}` : ''
    this.summaryTarget.hidden = !id
    this.recordButtonTarget.hidden = Boolean(id)
    this.dialogTarget.close()
    const nextButton = id ? this.editButtonTarget : this.recordButtonTarget
    nextButton.focus()
  }
}

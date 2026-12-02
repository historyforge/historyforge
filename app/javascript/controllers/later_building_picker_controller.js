import { Controller } from 'stimulus'

export default class extends Controller {
  static targets = ['dialog', 'editLink']

  open() {
    this.dialogTarget.showModal()
  }

  close() {
    this.dialogTarget.close()
  }

  preventSubmit(event) {
    if (event.key === 'Enter' && event.target.matches('input')) event.preventDefault()
  }

  clear() {
    this.editLinkTarget.classList.add('d-none')
  }

  select({ detail }) {
    this.editLinkTarget.href = this.element.dataset.editUrl.replace('BUILDING_ID', encodeURIComponent(detail.id))
    this.editLinkTarget.classList.remove('d-none')
  }
}

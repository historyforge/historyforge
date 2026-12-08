import { Controller } from 'stimulus'
import AdvancedSearch from '../search/AdvancedSearch'

export default class extends Controller {
  connect() {
    this.requests = new AbortController()
    new AdvancedSearch(this.element.querySelector('form'), this.element.dataset.filtersUrl,
      JSON.parse(this.element.dataset.filters), this.requests.signal)
  }

  disconnect() {
    this.requests?.abort()
  }
}

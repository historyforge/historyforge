import { formatQuery, parseQuery, querySuggestions, withQueryNames } from './hfql'

const preferenceKey = 'historyforge:list-search-experience'

export default class QuerySearch {
  constructor(form, ready, criteria, signal) {
    this.panel = form.querySelector('#hfql-search')
    if (!this.panel) return

    this.form = form
    this.criteria = criteria
    this.signal = signal
    this.input = this.panel.querySelector('#hfql-input')
    this.list = this.panel.querySelector('#hfql-suggestions')
    this.error = this.panel.querySelector('#hfql-error')
    this.submit = this.panel.querySelector('[data-query-submit]')
    this.clearButton = this.panel.querySelector('[data-clear-query]')
    this.switchButton = form.querySelector('#list-search-switch')
    this.useBuilder = form.querySelector('[data-use-builder]')
    this.builder = form.querySelector('#filter-builder-panel')
    this.ungroupableScopes = JSON.parse(this.panel.dataset.ungroupableScopes)
    this.load(ready)
    form.addEventListener('formdata', event => this.writeCriteria(event.formData), { signal })
  }

  async load(ready) {
    const filters = await ready
    if (this.signal.aborted || !filters) return
    this.filters = withQueryNames(filters)

    const { query, scopes } = formatQuery(this.criteria, this.filters, this.ungroupableScopes)
    this.input.value = query
    this.hasAppliedQuery = Boolean(query)
    this.updateClearButton()
    this.untouched = Object.fromEntries(Object.entries(this.criteria).filter(([scope]) => !scopes.includes(scope)))
    this.panel.querySelector('#hfql-other-filters').hidden = !Object.keys(this.untouched).length
    this.renderFieldReference()
    this.bindEvents()

    let useQuerySearch = true
    try {
      useQuerySearch = localStorage.getItem(preferenceKey) !== 'false'
    } catch { /* storage unavailable */ }
    this.showMode(useQuerySearch)
    this.switchButton.hidden = false
  }

  showMode(useQuerySearch) {
    this.builder.hidden = useQuerySearch
    this.panel.hidden = !useQuerySearch
    this.closeSuggestions()
  }

  bindEvents() {
    const options = { signal: this.signal }
    for (const button of [this.switchButton, this.useBuilder]) {
      button.addEventListener('click', () => {
        const useQuerySearch = button === this.switchButton
        this.showMode(useQuerySearch)
        if (useQuerySearch) this.input.focus()
        else this.builder.querySelector('button').focus()
        try { localStorage.setItem(preferenceKey, String(useQuerySearch)) } catch { /* storage unavailable */ }
      }, options)
    }
    for (const event of ['focus', 'click', 'input']) {
      this.input.addEventListener(event, () => this.updateSuggestions(), options)
    }
    this.input.addEventListener('input', () => {
      this.showError('')
      this.updateClearButton()
    }, options)
    this.clearButton.addEventListener('click', () => {
      this.input.value = ''
      this.showError('')
      this.updateClearButton()
      if (this.hasAppliedQuery) this.form.requestSubmit(this.submit)
      else this.input.focus()
    }, options)
    this.input.addEventListener('blur', () => this.closeSuggestions(), options)
    this.input.addEventListener('keydown', event => this.onKeydown(event), options)
    this.list.addEventListener('mousedown', event => event.preventDefault(), options)
    this.list.addEventListener('click', event => {
      const option = event.target.closest('[data-query-option]')
      if (option) this.choose(Number(option.dataset.queryOption))
    }, options)
    this.form.addEventListener('submit', event => {
      if (event.submitter !== this.submit) return

      this.closeSuggestions()
      try {
        this.pending = parseQuery(this.input.value, this.filters, this.ungroupableScopes)
        this.showError('')
        // Turbo and the native form both construct FormData during submission.
        setTimeout(() => { this.pending = null }, 0)
      } catch (error) {
        event.preventDefault()
        this.input.focus()
        this.closeSuggestions()
        this.showError(error.message)
      }
    }, options)
  }

  writeCriteria(formData) {
    if (!this.pending) return

    for (const name of [...formData.keys()]) {
      if (name.startsWith('s[')) formData.delete(name)
    }
    const criteria = { ...this.untouched, ...this.pending }
    if (this.pending.g && this.untouched.g) {
      criteria.g = [...Object.values(this.untouched.g), ...this.pending.g]
    }
    appendCriteria(formData, 's', criteria)
  }

  showError(message) {
    this.error.textContent = message
    this.error.hidden = !message
    this.input.setAttribute('aria-invalid', String(Boolean(message)))
  }

  updateClearButton() {
    this.clearButton.hidden = !this.input.value && !this.hasAppliedQuery
    this.input.classList.toggle('rounded-end', this.clearButton.hidden)
  }

  updateSuggestions() {
    this.caret = this.input.selectionStart
    const tail = this.input.value.slice(this.caret)
    this.suggestions = tail && !/^\s/.test(tail) ? []
      : querySuggestions(this.input.value.slice(0, this.caret), this.filters)
    this.list.replaceChildren(...this.suggestions.map(({ label, detail }, index) => {
      const option = document.createElement('div')
      option.id = `hfql-option-${index}`
      option.dataset.queryOption = index
      option.className = 'list-group-item list-group-item-action py-1'
      option.setAttribute('role', 'option')
      option.setAttribute('aria-selected', 'false')
      option.append(label)
      if (detail && detail !== label) {
        const description = document.createElement('small')
        description.className = 'ms-2 opacity-75'
        description.textContent = detail
        option.append(description)
      }
      return option
    }))
    this.active = -1
    this.list.hidden = !this.suggestions.length
    this.input.setAttribute('aria-expanded', String(!this.list.hidden))
    this.input.removeAttribute('aria-activedescendant')
  }

  closeSuggestions() {
    this.list.hidden = true
    this.input.setAttribute('aria-expanded', 'false')
    this.input.removeAttribute('aria-activedescendant')
    this.active = -1
  }

  onKeydown(event) {
    if (event.isComposing) return

    if (event.key === 'Enter') {
      event.preventDefault()
      if (!this.list.hidden && this.active >= 0) this.choose(this.active)
      else this.form.requestSubmit(this.submit)
    } else if (event.key === 'Escape' && !this.list.hidden) {
      event.preventDefault()
      this.closeSuggestions()
    } else if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
      if (this.list.hidden) this.updateSuggestions()
      if (this.list.hidden) return

      event.preventDefault()
      const direction = event.key === 'ArrowDown' ? 1 : -1
      if (this.active >= 0) this.markOption(this.active, false)
      else if (direction === -1) this.active = 0
      const count = this.suggestions.length
      this.active = (this.active + direction + count) % count
      this.markOption(this.active, true)
      const option = this.list.children[this.active]
      this.input.setAttribute('aria-activedescendant', option.id)
      option.scrollIntoView({ block: 'nearest' })
    }
  }

  markOption(index, selected) {
    const option = this.list.children[index]
    option.classList.toggle('active', selected)
    option.setAttribute('aria-selected', String(selected))
  }

  choose(index) {
    const { text, start } = this.suggestions[index]
    this.input.setRangeText(text, start, this.caret, 'end')
    this.showError('')
    this.updateClearButton()
    this.updateSuggestions()
  }

  renderFieldReference() {
    const reference = this.panel.querySelector('[data-query-reference]')
    for (const config of Object.values(this.filters)) {
      const label = document.createElement('dt')
      const name = document.createElement('code')
      name.textContent = config.queryName
      label.append(`${config.label} `, name)
      const operators = document.createElement('dd')
      operators.textContent = Object.values(config.scopes).join(', ')
      reference.append(label, operators)
    }
  }
}

function appendCriteria(formData, name, value) {
  if (value == null || value === '') return

  if (Array.isArray(value)) {
    value.forEach((item, index) => {
      appendCriteria(formData, `${name}[${typeof item === 'object' ? index : ''}]`, item)
    })
  } else if (typeof value === 'object') {
    for (const [key, item] of Object.entries(value)) appendCriteria(formData, `${name}[${key}]`, item)
  } else {
    formData.append(name, value)
  }
}

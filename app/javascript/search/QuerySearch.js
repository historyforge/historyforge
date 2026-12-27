import { requiresHumanCheck } from './humanCheck'
import { cleanQueryInput, creatorSuggestionTerm, encodeQueryValue, formatQuery, listValueHint, parseQuery, querySuggestions, queryValueHint, recordedValueSuggestionTerm, unfinishedField, withQueryNames } from './hfql'
import { creationFormCriteria, creationQueryCriteria, creationQueryFields, creationQueryScopes, creatorQueryValue } from './creationQuery'
import CensusRefinements from './CensusRefinements'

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
    const creation = this.panel.querySelector('[data-query-creation]')
    if (creation) {
      this.creationFilters = JSON.parse(creation.dataset.queryCreation)
      this.creationFilters.creatorIds = new Map()
      if (this.creationFilters.creator) this.rememberCreator(this.creationFilters.creator)
      this.ungroupableScopes.push(...creationQueryScopes)
    }
    this.filters = withQueryNames(this.creationFilters ? { ...filters, ...creationQueryFields(this.creationFilters) } : filters)

    const criteria = this.creationFilters ? creationQueryCriteria(this.criteria, this.creationFilters) : this.criteria
    const { query, scopes } = formatQuery(criteria, this.filters, this.ungroupableScopes)
    this.input.value = query
    this.hasAppliedQuery = Boolean(query)
    this.updateClearButton()
    this.untouched = Object.fromEntries(Object.entries(criteria).filter(([scope]) => !scopes.includes(scope)))
    const otherFilters = this.panel.querySelector('#hfql-other-filters')
    otherFilters.hidden = otherFilters.dataset.extraFilters !== 'true' && !Object.keys(this.untouched).length
    this.renderFieldReference()
    this.bindEvents()
    if (this.form.querySelector('[data-refine-toggle]')) this.refinements = new CensusRefinements(this)

    let useQuerySearch = false
    try {
      useQuerySearch = localStorage.getItem(preferenceKey) === 'true'
    } catch { /* storage unavailable */ }
    this.showMode(useQuerySearch)
    this.switchButton.hidden = false
  }

  showMode(useQuerySearch) {
    this.builder.hidden = useQuerySearch
    this.panel.hidden = !useQuerySearch
    this.refinements?.show(useQuerySearch)
    this.closeSuggestions()
  }

  bindEvents() {
    const options = { signal: this.signal }
    for (const button of [this.switchButton, this.useBuilder]) {
      button.addEventListener('click', () => {
        const useQuerySearch = button === this.switchButton
        this.showMode(useQuerySearch)
        if (useQuerySearch) {
          this.input.focus()
          this.closeSuggestions()
        } else {
          this.builder.querySelector('button').focus()
        }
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
      if (option) this.choose(this.suggestions[Number(option.dataset.queryOption)])
    }, options)
    this.form.addEventListener('submit', event => {
      if (event.submitter !== this.submit) return

      this.closeSuggestions()
      try {
        const query = cleanQueryInput(this.input.value)
        const criteria = parseQuery(query, this.filters, this.ungroupableScopes)
        this.pending = this.creationFilters ? creationFormCriteria(criteria, this.creationFilters) : criteria
        this.input.value = query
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
    this.suggestionLookup?.abort()
    this.recordedCompletion = null
    this.caret = this.input.selectionStart
    const tail = this.input.value.slice(this.caret)
    const beforeCaret = this.input.value.slice(0, this.caret)
    const canSuggest = !tail || /^\s/.test(tail)
    const suggestions = canSuggest ? querySuggestions(beforeCaret, this.filters) : []
    const creator = canSuggest && this.creationFilters?.lookupUrl ? creatorSuggestionTerm(beforeCaret) : null
    const recorded = canSuggest ? recordedValueSuggestionTerm(beforeCaret, this.filters) : null
    const hint = creator && creator.term.length < 2 ? 'Type a name to find a creator.'
      : recorded?.listValue ? listValueHint
      : recorded ? `Type to find a recorded value for ${recorded.label}.`
      : canSuggest && queryValueHint(beforeCaret, this.filters)
    this.renderSuggestions(suggestions, hint)
    if (creator) this.lookupCreators(beforeCaret, suggestions, creator)
    if (recorded) this.lookupRecordedValues(beforeCaret, suggestions, recorded)
  }

  rememberCreator(creator) {
    const value = creatorQueryValue(creator, this.creationFilters.userId)
    this.creationFilters.creatorIds.set(value.toLowerCase(), String(creator.id))
    return value
  }

  lookupCreators(beforeCaret, suggestions, { term, start, trailingSpace }) {
    if (term.length < 2) return
    const value = term.toLowerCase()
    if (trailingSpace && (value === 'me' || /^\d+$/.test(value) || this.creationFilters.creatorIds.has(value))) return

    const url = new URL(this.creationFilters.lookupUrl, document.baseURI)
    url.searchParams.set('term', term)
    this.fetchSuggestions(url, beforeCaret, creators => {
      const options = creators.map(creator => ({
        label: creator.name,
        detail: creator.name === creator.login ? '' : creator.login,
        text: `${encodeQueryValue(this.rememberCreator(creator))} `,
        start
      }))
      this.renderSuggestions([...suggestions, ...options])
    })
  }

  lookupRecordedValues(beforeCaret, suggestions, { field, label, term, start, listValue, selected }, append = false) {
    const grid = document.getElementById('grid')
    const url = new URL(grid.dataset.resultsUrl, document.baseURI)
    url.searchParams.set('query_values', field)
    url.searchParams.set('term', term)
    for (const scope of Object.keys(this.filters[field].scopes)) {
      url.searchParams.delete(`s[${scope}]`)
      url.searchParams.delete(`s[${scope}][]`)
    }
    const completion = !append && term ? { beforeCaret, term, options: null, requested: false } : null
    this.recordedCompletion = completion
    this.fetchSuggestions(url, beforeCaret, values => {
      const options = values.filter(value => !selected.includes(value.toLowerCase())).map(value => ({
        label: value,
        text: (append ? ',' : '') + encodeQueryValue(value) + (listValue ? '' : ' '),
        start: append ? beforeCaret.length : start,
        listValue
      }))
      if (completion) {
        completion.options = options
        if (completion.requested) {
          this.completeRecordedValue()
          return
        }
      }
      const hint = listValue ? listValueHint : options.length ? undefined : `No recorded ${label} values found.`
      this.renderSuggestions([...options, ...suggestions], hint)
    })
  }

  fetchSuggestions(url, beforeCaret, render) {
    const lookup = new AbortController()
    this.suggestionLookup = lookup
    const signal = AbortSignal.any([lookup.signal, this.signal])
    const timer = setTimeout(async () => {
      try {
        const response = await fetch(url, { signal, headers: { Accept: 'application/json' } })
        if (requiresHumanCheck(response)) return
        const values = response.ok ? await response.json() : []
        if (signal.aborted || this.input.value.slice(0, this.input.selectionStart) !== beforeCaret) return

        render(values)
      } catch (error) {
        if (!signal.aborted) {
          console.error('Could not load search suggestions', error)
          if (this.input.value.slice(0, this.input.selectionStart) === beforeCaret) render([])
        }
      }
    }, 250)
    signal.addEventListener('abort', () => clearTimeout(timer), { once: true })
  }

  renderSuggestions(suggestions, hint) {
    this.suggestions = suggestions
    this.optionElements = this.suggestions.map(({ label, detail }, index) => {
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
    })
    this.list.replaceChildren(...this.optionElements)
    if (hint) {
      const instruction = document.createElement('div')
      instruction.className = 'list-group-item small text-body-secondary'
      instruction.setAttribute('role', 'presentation')
      instruction.textContent = hint
      this.list.prepend(instruction)
    }
    this.active = -1
    this.list.hidden = !this.suggestions.length && !hint
    this.input.setAttribute('aria-expanded', String(!this.list.hidden))
    this.input.removeAttribute('aria-activedescendant')
  }

  closeSuggestions() {
    this.suggestionLookup?.abort()
    this.recordedCompletion = null
    this.list.hidden = true
    this.input.setAttribute('aria-expanded', 'false')
    this.input.removeAttribute('aria-activedescendant')
    this.active = -1
  }

  onKeydown(event) {
    if (event.isComposing) return

    if (event.key === 'Enter') {
      event.preventDefault()
      if (!this.list.hidden && this.active >= 0) this.choose(this.suggestions[this.active])
      else if (!this.completeField() && !this.completeRecordedValue()) this.form.requestSubmit(this.submit)
    } else if (event.key === 'Escape' && !this.list.hidden) {
      event.preventDefault()
      this.closeSuggestions()
    } else if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
      if (this.list.hidden) this.updateSuggestions()
      if (!this.suggestions.length) return

      event.preventDefault()
      const direction = event.key === 'ArrowDown' ? 1 : -1
      if (this.active >= 0) this.markOption(this.active, false)
      else if (direction === -1) this.active = 0
      const count = this.suggestions.length
      this.active = (this.active + direction + count) % count
      this.markOption(this.active, true)
      const option = this.optionElements[this.active]
      this.input.setAttribute('aria-activedescendant', option.id)
      option.scrollIntoView({ block: 'nearest' })
    }
  }

  markOption(index, selected) {
    const option = this.optionElements[index]
    option.classList.toggle('active', selected)
    option.setAttribute('aria-selected', String(selected))
  }

  completeField() {
    const caret = this.input.selectionStart
    const tail = this.input.value.slice(caret)
    if (tail && !/^[\s)]/.test(tail)) return false

    const beforeCaret = this.input.value.slice(0, caret)
    const fragment = unfinishedField(beforeCaret)
    if (!fragment) return false

    const first = querySuggestions(beforeCaret.trimEnd(), this.filters).find(suggestion => suggestion.kind === 'field')
    this.choose(first || { text: '', start: fragment.start }, caret)
    return true
  }

  completeRecordedValue() {
    const completion = this.recordedCompletion
    const caret = this.input.selectionStart
    if (!completion || completion.beforeCaret !== this.input.value.slice(0, caret)) return false
    if (!completion.options) {
      completion.requested = true
      return true
    }

    const { options, term } = completion
    if (options.length && !options.some(option => option.label.toLowerCase() === term.toLowerCase())) {
      this.choose(options[0], caret)
      return true
    }
    if (completion.requested) {
      this.form.requestSubmit(this.submit)
      return true
    }
    return false
  }

  choose({ text, start, caretOffset, prompt, listValue }, caret = this.caret) {
    this.input.setRangeText(text, start, caret, 'end')
    if (caretOffset !== undefined) this.input.setSelectionRange(start + caretOffset, start + caretOffset)
    this.showError('')
    this.updateClearButton()
    if (prompt) this.renderSuggestions([], prompt)
    else if (listValue) this.continueList()
    else this.updateSuggestions()
  }

  continueList() {
    this.suggestionLookup?.abort()
    this.recordedCompletion = null
    this.caret = this.input.selectionStart
    const beforeCaret = this.input.value.slice(0, this.caret)
    const nextValue = `${beforeCaret},`
    const recorded = recordedValueSuggestionTerm(nextValue, this.filters)
    const options = querySuggestions(nextValue, this.filters).filter(option => option.listValue).map(option => ({
      ...option, start: this.caret, text: `,${option.text}`
    }))
    this.renderSuggestions(options, listValueHint)
    if (recorded) this.lookupRecordedValues(beforeCaret, options, recorded, true)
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

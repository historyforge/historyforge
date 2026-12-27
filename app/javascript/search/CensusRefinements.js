import { requiresHumanCheck } from './humanCheck'
import { formatQuery, parseQuery } from './hfql'

const preferenceKey = 'historyforge:census-refinements'

function matchesValue(current, value) {
  if (Array.isArray(current) !== Array.isArray(value)) return false
  if (Array.isArray(current)) return current.length === 1 && matchesValue(current[0], value[0])
  return typeof current === 'string' && current.toLowerCase() === value.toLowerCase()
}

function matchingGroup(criteria, scope, value) {
  return criteria.g?.findIndex(group =>
    group.m === 'and' && Object.keys(group).length === 2 && matchesValue(group[scope], value)
  ) ?? -1
}

export default class CensusRefinements {
  constructor(search) {
    this.search = search
    this.panel = document.getElementById('census-refinements')
    this.toggle = search.form.querySelector('[data-refine-toggle]')
    this.applied = parseQuery(search.input.value, search.filters, search.ungroupableScopes)
    this.toggle.addEventListener('click', () => {
      this.open = !this.open
      try { sessionStorage.setItem(preferenceKey, String(this.open)) } catch { /* storage unavailable */ }
      this.show(true)
    }, { signal: search.signal })
    try { this.open = sessionStorage.getItem(preferenceKey) === 'true' } catch { /* storage unavailable */ }
  }

  show(queryMode) {
    this.toggle.hidden = !queryMode
    this.panel.hidden = !queryMode || !this.open
    this.toggle.setAttribute('aria-expanded', String(!this.panel.hidden))
    if (!this.panel.hidden && !this.loading) this.load()
  }

  async load() {
    this.loading = true
    const grid = document.getElementById('grid')
    const url = new URL(grid.dataset.resultsUrl, document.baseURI)
    url.searchParams.set('refine', '1')
    try {
      const response = await fetch(url, { signal: this.search.signal, headers: { Accept: 'application/json' } })
      if (requiresHumanCheck(response)) return
      if (!response.ok) throw new Error(`HTTP ${response.status}`)
      const groups = await response.json()
      if (this.search.signal.aborted) return

      this.panel.replaceChildren()
      for (const group of groups) this.renderGroup(group)
      if (this.panel.childElementCount === 0) this.panel.textContent = 'No values to refine.'
    } catch {
      if (this.search.signal.aborted) return
      this.panel.textContent = 'Could not load filters.'
      this.loading = false
    }
  }

  renderGroup({ field, label, values }) {
    const config = this.search.filters[field]
    if (!config) return

    const section = document.createElement('details')
    section.className = 'census-facet'
    section.open = true
    const heading = document.createElement('summary')
    const chevron = document.createElement('i')
    chevron.className = 'fa fa-chevron-right'
    chevron.setAttribute('aria-hidden', 'true')
    heading.append(chevron, label)
    section.append(heading)

    for (const [value, count] of values) {
      const scope = config.type === 'checkboxes' ? `${field}_in` : `${field}_eq`
      const filterValue = config.type === 'checkboxes' ? [value] : value
      const selection = { [scope]: filterValue }
      const { query } = formatQuery(selection, this.search.filters)
      if (!query) continue
      const selected = matchesValue(this.applied[scope], filterValue) || matchingGroup(this.applied, scope, filterValue) >= 0

      const choice = config.choices?.find(item => Array.isArray(item) && String(item[1]) === value)
      const button = document.createElement('button')
      button.type = 'button'
      button.className = 'census-facet-value'
      button.setAttribute('aria-pressed', String(selected))
      const action = document.createElement('i')
      action.className = selected ? 'fa fa-minus' : 'fa fa-plus'
      action.setAttribute('aria-hidden', 'true')
      const name = document.createElement('span')
      name.textContent = choice?.[0] || value
      const total = document.createElement('span')
      total.className = 'census-facet-count'
      total.textContent = count.toLocaleString()
      button.setAttribute('aria-label', `${selected ? 'Remove' : 'Add'} ${label} filter: ${name.textContent} (${total.textContent})`)
      button.append(action, name, total)
      button.addEventListener('click', () => this.apply(query, scope, filterValue, selected), { signal: this.search.signal })
      section.append(button)
    }
    if (section.childElementCount > 1) this.panel.append(section)
  }

  apply(condition, scope, value, selected) {
    const { input, filters, ungroupableScopes } = this.search
    const query = input.value.trim()
    let criteria
    try {
      criteria = parseQuery(query, filters, ungroupableScopes)
    } catch (error) {
      this.search.showError(error.message)
      input.focus()
      return
    }

    const directMatch = matchesValue(criteria[scope], value)
    const groupIndex = matchingGroup(criteria, scope, value)
    if (selected) {
      if (directMatch) delete criteria[scope]
      if (groupIndex >= 0) criteria.g.splice(groupIndex, 1)
      input.value = formatQuery(criteria, filters, ungroupableScopes).query
    } else if (!directMatch && groupIndex < 0) {
      const isDisjunction = Object.keys(criteria).length === 1 && criteria.g?.length === 1 && criteria.g[0].m === 'or'
      const existing = isDisjunction ? `(${query})` : query
      const addition = Object.hasOwn(criteria, scope) ? `(${condition})` : condition
      input.value = [existing, addition].filter(Boolean).join(' ')
    }
    this.search.form.requestSubmit(this.search.submit)
  }
}

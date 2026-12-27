import { requiresHumanCheck } from '../search/humanCheck'
import { Controller } from 'stimulus'
import AdvancedSearch from '../search/AdvancedSearch'
import QuerySearch from '../search/QuerySearch'
import * as components from '../js/cell_renderers'
import { gridRequestURL, readGridSort, writeGridSort } from '../search/gridRequestURL'

export default class extends Controller {
  connect() {
    if (this.api) return

    this.element.replaceChildren()
    this.requests = new AbortController()
    this.url = new URL(this.element.dataset.resultsUrl, document.baseURI)
    this.initialSort = readGridSort(this.url.searchParams)
    const columns = JSON.parse(this.element.dataset.columns)
    const sortByColumn = new Map(this.initialSort.map(({ colId, sort }, index) => [colId, { sort, index }]))
    for (const column of columns) {
      const order = sortByColumn.get(column.colId || column.field)
      if (!order || !column.sortable) continue

      column.initialSort = order.sort
      column.initialSortIndex = order.index
    }

    this.activeSort = null
    const form = document.getElementById('new_s')
    if (form) {
      const criteria = JSON.parse(this.element.dataset.filters)
      const search = new AdvancedSearch(form, this.element.dataset.filtersUrl, criteria, this.requests.signal)
      new QuerySearch(form, search.ready, criteria, this.requests.signal)
      form.addEventListener('formdata', ({ formData }) => {
        const sortModel = this.activeSort || this.initialSort
        writeGridSort(formData, sortModel)
        const hasFilters = [...formData.keys()].some(key => key.startsWith('s[') || key.startsWith('summary_rows['))
        if (!hasFilters && !formData.get('scope') && !sortModel.length && formData.get('results') !== '1') {
          formData.set('reset', '1')
        }
      }, { signal: this.requests.signal })
    }

    const options = {
      components,
      columnDefs: columns,
      defaultColDef: { width: 100, resizable: true },
      rowSelection: 'single',
      rowModelType: 'infinite',
      onSortChanged: event => this.updateSort(event.columnApi),
      datasource: { getRows: params => this.loadRows(params) }
    }
    new window.agGrid.Grid(this.element, options)
    this.api = options.api
  }

  disconnect() {
    this.requests?.abort()
    this.api?.destroy()
    this.api = null
  }

  updateSort(columnApi) {
    if (!this.api || this.requests.signal.aborted) return

    const sortModel = columnApi.getColumnState()
      .filter(column => column.sort)
      .sort((left, right) => left.sortIndex - right.sortIndex)
    this.activeSort = sortModel
    const url = new URL(location.href)
    writeGridSort(url.searchParams, sortModel)
    history.replaceState(history.state, '', url)

    for (const link of document.querySelectorAll('[data-grid-csv], [data-grid-sort-link]')) {
      const actionURL = new URL(link.href)
      writeGridSort(actionURL.searchParams, sortModel)
      link.href = actionURL
    }

    const columns = document.getElementById('grid-columns-form')
    const action = new URL(columns.action)
    writeGridSort(action.searchParams, sortModel)
    columns.action = action
  }

  async loadRows(params) {
    const { signal } = this.requests
    if (signal.aborted) return
    try {
      // AG Grid's sort model omits sort columns absent from the current layout.
      const sortModel = this.activeSort ? params.sortModel : this.initialSort
      const response = await fetch(gridRequestURL(this.url, { ...params, sortModel }), {
        headers: { Accept: 'application/json' },
        cache: 'no-store',
        signal
      })
      if (requiresHumanCheck(response)) return
      if (!response.ok) throw new Error(`HTTP ${response.status}`)
      const rows = await response.json()
      if (signal.aborted) return
      const lastRow = rows.length < params.endRow - params.startRow ? params.startRow + rows.length : undefined
      params.successCallback(rows, lastRow)
    } catch (error) {
      if (signal.aborted) return
      console.error('Could not load grid rows', error)
      params.failCallback()
    }
  }
}

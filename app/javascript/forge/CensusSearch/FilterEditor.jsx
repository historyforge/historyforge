import React, { useEffect, useRef } from 'react'
import AdvancedSearch from '../../search/AdvancedSearch'

export default function FilterEditor({ filters, conditions, applyFilters }) {
  const container = useRef(null)

  useEffect(() => {
    const template = document.getElementById('forge-census-filter-form')
    const form = template.content.firstElementChild.cloneNode(true)
    const dialog = form.querySelector('.modal')
    const controller = new AbortController()
    const editable = Object.values(filters).flatMap(config => Object.keys(config.scopes || {}))
    const preserved = Object.fromEntries(Object.entries(conditions || {}).filter(([scope]) =>
      !editable.includes(scope) && !editable.includes(scope.replace(/_eq$/, '_in'))))
    container.current.replaceChildren(form)
    new AdvancedSearch(form, filters, conditions || {}, controller.signal)

    form.addEventListener('submit', event => {
      event.preventDefault()
      const next = { ...preserved }
      for (const [name, value] of new FormData(form)) {
        const match = /^s\[([^\]]+)\](\[\])?$/.exec(name)
        if (!match) continue

        const [, scope, multiple] = match
        if (multiple) {
          next[scope] ||= []
          next[scope].push(value)
        } else {
          next[scope] = value
        }
      }
      applyFilters(next)
    }, { signal: controller.signal })

    return () => {
      controller.abort()
      const modal = window.bootstrap.Modal.getInstance(dialog)
      modal?.hide()
      modal?.dispose()
      form.remove()
    }
  }, [filters, conditions, applyFilters])

  return <div ref={container} />
}

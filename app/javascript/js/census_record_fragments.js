const fragmentFallbacks = new WeakMap()

function loadRecordFragment(frame) {
  if (!frame || frame.hasAttribute('src')) return

  const query = new URLSearchParams(window.location.search)
  const navigation = Array.from(query).filter(([key]) => key.startsWith('navigation['))
  const url = new URL(window.location.pathname, window.location.origin)
  url.searchParams.set('record_fragment', frame.dataset.recordFragment)
  for (const [key, value] of navigation) url.searchParams.append(key, value)

  fragmentFallbacks.set(frame, Array.from(frame.childNodes, node => node.cloneNode(true)))
  if (frame.dataset.recordFragment === 'navigation' && query.get('navigation[results]') === '1') {
    // A click during the fetch should still use the originating grid.
    frame.querySelectorAll('a[rel~="prev"], a[rel~="next"]').forEach(link => {
      const destination = new URL(link.href)
      for (const [key, value] of navigation) destination.searchParams.append(key, value)
      link.href = destination.href
    })
  }
  frame.src = url.toString()
}

function loadSearchNavigation() {
  const frame = document.querySelector('turbo-frame[data-record-fragment="navigation"]')
  if (!frame) return

  const explicit = new URLSearchParams(window.location.search).get('navigation[results]') === '1'
  const hint = frame.dataset.searchHintCookie
  const saved = hint && document.cookie.split(';').some(cookie => cookie.trim() === `${hint}=1`)
  if (explicit || saved) loadRecordFragment(frame)
}

document.addEventListener('turbo:load', () => {
  if (document.documentElement.hasAttribute('data-turbo-preview')) return

  loadSearchNavigation()
  loadRecordFragment(document.getElementById('person-record-localities'))
})
document.addEventListener('show.bs.dropdown', event => {
  loadRecordFragment(event.target.parentElement.querySelector('#census-record-localities'))
})

// Restore the public placeholders and default links in Turbo history snapshots.
document.addEventListener('turbo:before-cache', () => {
  document.querySelectorAll('turbo-frame[data-record-fragment]').forEach(frame => {
    if (!frame.hasAttribute('src')) return

    frame.removeAttribute('src')
    frame.removeAttribute('complete')
    frame.replaceChildren(...(fragmentFallbacks.get(frame) || []))
  })
})

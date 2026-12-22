const navigationFallbacks = new WeakMap()

function loadRecordFragment(frame) {
  if (!frame || frame.hasAttribute('src')) return

  const url = new URL(window.location.pathname, window.location.origin)
  url.searchParams.set('record_fragment', frame.dataset.recordFragment)
  for (const [key, value] of new URLSearchParams(window.location.search)) {
    if (key.startsWith('navigation[')) url.searchParams.append(key, value)
  }
  frame.src = url.toString()
}

function loadSearchNavigation() {
  if (document.documentElement.hasAttribute('data-turbo-preview')) return

  const frame = document.getElementById('census-record-navigation')
  if (!frame) return

  const explicit = new URLSearchParams(window.location.search).get('navigation[results]') === '1'
  const saved = document.cookie.split(';').some(cookie => cookie.trim() === `${frame.dataset.searchHintCookie}=1`)
  if (explicit || saved) {
    if (!frame.hasAttribute('src')) {
      navigationFallbacks.set(frame, [...frame.childNodes].map(node => node.cloneNode(true)))
    }
    loadRecordFragment(frame)
  }
}

document.addEventListener('turbo:load', loadSearchNavigation)

document.addEventListener('show.bs.dropdown', event => {
  loadRecordFragment(event.target.parentElement.querySelector('#census-record-localities'))
})

// Restore the public placeholders and default links in Turbo history snapshots.
document.addEventListener('turbo:before-cache', () => {
  document.querySelectorAll('turbo-frame[data-record-fragment]').forEach(frame => {
    if (!frame.hasAttribute('src')) return

    frame.removeAttribute('src')
    frame.removeAttribute('complete')
    frame.replaceChildren(...(navigationFallbacks.get(frame) || []))
  })
})

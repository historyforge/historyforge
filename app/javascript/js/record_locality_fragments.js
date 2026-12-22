const fragmentFallbacks = new WeakMap()

function loadRecordFragment(frame) {
  if (!frame || frame.hasAttribute('src')) return

  const query = new URLSearchParams(window.location.search)
  const navigation = Array.from(query).filter(([key]) => key.startsWith('navigation['))
  const url = new URL(window.location.pathname, window.location.origin)
  url.searchParams.set('record_fragment', frame.dataset.recordFragment)
  for (const [key, value] of navigation) url.searchParams.append(key, value)

  fragmentFallbacks.set(frame, Array.from(frame.childNodes, node => node.cloneNode(true)))
  frame.src = url.toString()
}

document.addEventListener('turbo:load', () => {
  if (document.documentElement.hasAttribute('data-turbo-preview')) return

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

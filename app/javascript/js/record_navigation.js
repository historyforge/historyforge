document.addEventListener('turbo:load', () => {
  const bar = document.querySelector('[data-record-navigation]')
  if (!bar) return

  const query = new URLSearchParams(window.location.search)
  if (query.get('navigation[results]') !== '1') return

  const criteria = new URLSearchParams(Array.from(query).filter(([key]) => key.startsWith('navigation[')))
  for (const link of bar.querySelectorAll('a')) {
    const destination = new URL(link.href)
    destination.search = criteria.toString()
    link.setAttribute('href', destination.pathname + destination.search)
  }
})

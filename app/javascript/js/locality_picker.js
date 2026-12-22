const pickerFrame = 'turbo-frame[data-locality-picker-url]'

function labelFor(frame) {
  return frame.closest('[data-locality-picker]').querySelector('[data-locality-picker-label]')
}

document.addEventListener('turbo:load', () => {
  if (document.documentElement.hasAttribute('data-turbo-preview')) return

  const frame = document.querySelector(pickerFrame)
  if (!frame || frame.hasAttribute('src')) return

  const { pathname, search, hash } = window.location
  const url = new URL(frame.dataset.localityPickerUrl, window.location.href)
  url.searchParams.set('return_to', pathname + search + hash)
  frame.src = url.toString()
})

document.addEventListener('turbo:frame-load', ({ target }) => {
  if (!target.matches(pickerFrame)) return

  const selected = target.querySelector('[data-locality-label]')
  labelFor(target).textContent = selected?.dataset.localityLabel || 'Localities'
})

document.addEventListener('turbo:before-cache', () => {
  const frame = document.querySelector(pickerFrame)
  if (!frame) return

  const label = labelFor(frame)
  window.bootstrap.Dropdown.getInstance(label)?.hide()
  label.textContent = 'Localities'
  frame.removeAttribute('src')
  frame.removeAttribute('complete')
  frame.replaceChildren()
})

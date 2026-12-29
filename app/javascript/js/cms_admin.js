document.addEventListener('change', ({ target }) => {
  if (target.id !== 'cms_page_title' || !document.getElementById('cms_page_automatic_url_alias')?.checked) return
  document.getElementById('cms_page_url_path').value = target.value.trim().toLowerCase()
    .replace(/[^-a-z0-9~\s\.:;+=_]/g, '').replace(/[\s\.:;=+]+/g, '-')
})

document.addEventListener('submit', event => {
  if (event.target.id !== 'cms-page-form') return
  const next = event.target.elements.namedItem('next')
  if (event.submitter?.matches('.save-edit')) next.value = 'edit'
  if (event.submitter?.matches('.save-view')) next.value = 'view'
  if (!next.value) event.preventDefault()
})

document.addEventListener('click', event => {
  const button = event.target.closest('#add-section .dropdown-item')
  if (!button) return
  const widget = button.id.match(/^add-(picture|embed|audio|document|text)-button$/)?.[1]
  if (!widget) return
  event.preventDefault()
  const name = window.prompt(`What is your administrative name for this ${widget} section?`)
  if (name?.trim()) addWidget(widget, name.trim())
})

let widgetSequence = 0
function addWidget(widget, name) {
  const codeName = name.toLowerCase().replace(/\W+/g, '-')
  const id = `new-widget-${++widgetSequence}`
  const template = document.getElementById(`new_${widget}_fields`)
  const pane = template.content.querySelector('.tab-pane').cloneNode(true)
  const index = String(Date.now() + widgetSequence)
  // Keep Rails field names, label targets and Trix input references in sync.
  for (const attribute of ['name', 'id', 'for', 'input', 'aria-describedby']) {
    pane.querySelectorAll(`[${attribute}*="new_widgets"]`).forEach(field => {
      field.setAttribute(attribute, field.getAttribute(attribute).replaceAll('new_widgets', index))
    })
  }
  pane.id = id
  pane.querySelector('input.id')?.remove()
  pane.querySelector('input.human_name').value = name
  pane.querySelector('input.name').value = codeName
  const heading = pane.querySelector('h3')
  const badge = document.createElement('span')
  badge.className = 'badge text-bg-danger ms-2'
  badge.textContent = 'Not Saved'
  heading.replaceChildren(name, badge)
  document.querySelector('#cms-page-form .tab-content').append(pane)

  const tab = document.createElement('a')
  tab.className = 'dropdown-item'
  tab.href = '#' + id
  tab.dataset.bsToggle = 'tab'
  tab.textContent = name
  document.querySelector('#cms-page-form .nav-tabs .dropdown-menu').append(tab)
  window.initializeCMS()
  window.bootstrap.Tab.getOrCreateInstance(tab).show()

  const tokens = document.getElementById('available-tokens')
  if (tokens) {
    tokens.textContent = [...document.querySelectorAll('.page-section input.name')].map(input => '{{' + input.value + '}}').join(', ')
  }
}

// A proxy can reject the whole multipart request before Rails can respond.
// Keep the editor and its file inputs in place, including on a gateway timeout.
document.addEventListener('turbo:before-fetch-response', event => {
  if (event.target.id !== 'cms-page-form') return
  const status = event.detail.fetchResponse.statusCode
  if (status !== 413 && status !== 504) return

  event.preventDefault()
  const alert = document.createElement('div')
  alert.className = 'alert alert-danger'
  alert.setAttribute('role', 'alert')
  alert.textContent = status === 413
    ? 'The combined page upload is too large. Choose smaller files or save fewer files at a time.'
    : 'The server timed out. Check the page in another tab before saving again. Your changes may have been saved.'
  document.getElementById('alerts').replaceChildren(alert)
  alert.scrollIntoView({ block: 'center' })
})

require('./js/cms_admin')
require('@rails/activestorage').start()

const codeMirrorUrl = 'https://cdn.jsdelivr.net/combine/' + [
  'npm/codemirror@5.65.21/lib/codemirror.min.js',
  'npm/codemirror@5.65.21/mode/xml/xml.min.js',
  'npm/codemirror@5.65.21/mode/javascript/javascript.min.js',
  'npm/codemirror@5.65.21/mode/css/css.min.js',
  'npm/codemirror@5.65.21/mode/htmlmixed/htmlmixed.min.js',
  'npm/codemirror@5.65.21/addon/fold/xml-fold.min.js',
  'npm/codemirror@5.65.21/addon/edit/closetag.min.js',
  'npm/codemirror@5.65.21/addon/edit/matchtags.min.js',
  'npm/codemirror@5.65.21/addon/edit/matchbrackets.min.js'
].join(',')

let codeMirror
let codeMirrorPromise

function loadCodeMirror() {
  codeMirrorPromise ||= new Promise((resolve, reject) => {
    const script = document.createElement('script')
    script.src = codeMirrorUrl
    script.crossOrigin = 'anonymous'
    script.onload = () => {
      if (window.CodeMirror?.fromTextArea && window.CodeMirror.modes?.htmlmixed) {
        resolve(window.CodeMirror)
      } else {
        script.remove()
        reject(new Error('CodeMirror did not initialize'))
      }
    }
    script.onerror = () => {
      script.remove()
      reject(new Error('Failed to load CodeMirror'))
    }
    document.head.appendChild(script)
  }).then(editor => {
    codeMirror = editor
    window.initializeCMS()
  }).catch(error => {
    codeMirrorPromise = undefined
    console.error(error)
  })
}

document.addEventListener('shown.bs.tab', () => {
  document.querySelectorAll('.CodeMirror').forEach(editor => editor.CodeMirror.refresh())
})

window.initializeCMS = () => {
  const textareas = document.querySelectorAll('textarea.codemirror')
  if (!textareas.length) return
  if (!codeMirror) {
    loadCodeMirror()
    return
  }

  textareas.forEach(textarea => {
    if (textarea.nextElementSibling?.classList.contains('CodeMirror')) return
    const editor = codeMirror.fromTextArea(textarea, {
      lineNumbers: true,
      theme: 'darcula',
      mode: textarea.dataset.mode || 'htmlmixed'
    })
    editor.setSize(null, 500)
  })
}

if (document.readyState === 'loading') {
  document.addEventListener('DOMContentLoaded', window.initializeCMS, { once: true })
} else {
  window.initializeCMS()
}
document.addEventListener('turbo:load', window.initializeCMS)

addEventListener('direct-upload:initialize', event => {
  const { target, detail } = event
  const { id, file } = detail
  target.insertAdjacentHTML('beforebegin', `
    <div id="direct-upload-${id}" class="direct-upload direct-upload--pending">
      <div id="direct-upload-progress-${id}" class="direct-upload__progress" style="width: 0%"></div>
      <span class="direct-upload__filename"></span>
    </div>
  `)
  target.previousElementSibling.querySelector('.direct-upload__filename').textContent = file.name
})

addEventListener('direct-upload:start', event => {
  const { id } = event.detail
  const element = document.getElementById(`direct-upload-${id}`)
  element.classList.remove('direct-upload--pending')
})

addEventListener('direct-upload:progress', event => {
  const { id, progress } = event.detail
  const progressElement = document.getElementById(`direct-upload-progress-${id}`)
  progressElement.style.width = `${progress}%`
})

addEventListener('direct-upload:error', event => {
  event.preventDefault()
  const { id, error } = event.detail
  const element = document.getElementById(`direct-upload-${id}`)
  element.classList.add('direct-upload--error')
  element.setAttribute('title', error)
})

addEventListener('direct-upload:end', event => {
  const { id } = event.detail
  const element = document.getElementById(`direct-upload-${id}`)
  element.classList.add('direct-upload--complete')
})

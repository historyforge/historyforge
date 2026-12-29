const assert = require('node:assert/strict')
const { test } = require('node:test')
const vm = require('node:vm')
const { buildSync } = require('esbuild')

const applicationScript = 'https://example.test/assets/application.js'

const code = buildSync({
  entryPoints: ['app/javascript/application.js'],
  bundle: true, platform: 'browser', format: 'iife', write: false,
  external: ['./js/*', './passkeys', './controllers', './loadMaps', '@hotwired/turbo-rails'],
}).outputFiles[0].text

function loadApplication(userAgent, host = 'https://airbrake.example.test') {
  const events = new EventTarget()
  const notices = []
  const requests = []
  const polls = []
  const window = {
    env: 'production',
    airbrakeCreds: { app_id: 1, api_key: 'test', host },
    addEventListener: events.addEventListener.bind(events),
    navigator: { userAgent },
    require: () => ({}),
    document: new EventTarget(),
    fetch(url, { body }) {
      requests.push(url)
      if (!body) return Promise.resolve({ status: 404 })
      notices.push(JSON.parse(body))
      return Promise.resolve({ status: 204 })
    },
    setInterval(fn, delay) { if (delay === 0) polls.push(fn) },
    clearInterval() {},
    setTimeout() {},
  }
  window.document.currentScript = { src: applicationScript }
  window.window = window
  vm.runInNewContext(code, window)

  function reportError({ message = '', filename = '', lineno = 0, colno = 0, error = null } = {}) {
    const event = Object.assign(new Event('error'), { message, filename, lineno, colno, error })
    // Browsers invoke both addEventListener callbacks and the legacy window.onerror handler.
    events.dispatchEvent(event)
    window.onerror?.(message, filename, lineno, colno, error)
  }

  return { events, notices, reportError, requests, polls }
}

test('custom error hosts receive notices without sending the project ID to Airbrake settings', () => {
  const { requests, polls, reportError } = loadApplication()
  polls.forEach(poll => poll())
  reportError({ error: new Error('test') })
  assert.deepEqual(requests, ['https://airbrake.example.test/api/v3/projects/1/notices?key=test'])
})

test('the default Airbrake API retains hosted settings', () => {
  const { requests, polls } = loadApplication(undefined, 'https://api.airbrake.io')
  polls.forEach(poll => poll())
  assert.equal(requests.length, 1)
  assert.equal(new URL(requests[0]).hostname, 'notifier-configs.airbrake.io')
})

test('window errors preserve the exception message and original stack', () => {
  const { notices, reportError } = loadApplication()
  const error = new TypeError('invalid map coordinates')
  reportError({ error, message: 'Uncaught TypeError: invalid map coordinates' })

  assert.equal(notices.length, 1)
  assert.equal(notices[0].context.windowError, true)
  const [reported] = notices[0].errors
  assert.equal(reported.type, 'TypeError')
  assert.equal(reported.message, error.message)
  assert.equal(reported.backtrace[0].file, __filename)
})

test('window errors without an exception report the browser-provided source location', () => {
  const { notices, reportError } = loadApplication()
  const filename = 'https://example.test/assets/application.js'
  reportError({ message: 'Unexpected identifier', filename, lineno: 12, colno: 34 })

  assert.equal(notices.length, 1)
  const [reported] = notices[0].errors
  assert.equal(reported.message, 'Unexpected identifier')
  assert.deepEqual(reported.backtrace, [{ function: '', file: filename, line: 12, column: 34 }])
})

test('empty window errors and opaque script errors do not send notices', () => {
  const { notices, reportError } = loadApplication()
  reportError()
  reportError({ message: 'Script error.' })

  assert.deepEqual(notices, [])
})

test('unhandled promise rejections report the reason once', () => {
  const { events, notices } = loadApplication()
  const reason = new Error('map layer failed to load')
  events.dispatchEvent(Object.assign(new Event('unhandledrejection'), { reason }))

  assert.equal(notices.length, 1)
  assert.equal(notices[0].context.unhandledRejection, true)
  assert.equal(notices[0].errors[0].message, reason.message)
})

const maskedSafariError = {
  name: 'TypeError',
  message: 'Cannot call a class as a function',
  stack: '@webkit-masked-url://hidden/:161:161060\n@webkit-masked-url://hidden/:161:163450',
}

test('Safari window errors with only masked extension frames do not send notices', () => {
  const { notices, reportError } = loadApplication()
  reportError({ error: maskedSafariError })

  assert.deepEqual(notices, [])
})

test('Safari rejections with only masked extension frames do not send notices', () => {
  const { events, notices } = loadApplication()
  events.dispatchEvent(Object.assign(new Event('unhandledrejection'), { reason: maskedSafariError }))

  assert.deepEqual(notices, [])
})

test('Safari errors with masked and visible frames still send a notice', () => {
  const { notices, reportError } = loadApplication()
  const stack = maskedSafariError.stack + `\ninitializeMaps@${applicationScript}:40:115000`
  reportError({ error: { ...maskedSafariError, stack } })

  assert.equal(notices.length, 1)
  assert.equal(notices[0].errors[0].backtrace[2].file, applicationScript)
})

const safariRejectionStack = [
  `@${applicationScript}:40:114387`,
  `Yl@${applicationScript}:40:112467`,
  'dispatchEvent@[native code]',
  'dispatch@webkit-masked-url://hidden/:54:12285',
  '@webkit-masked-url://hidden/:54:13777',
]

const safariUserAgent = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.3.1 Mobile/15E148 Safari/604.1'
const extensionMessage = 'Invalid call to runtime.sendMessage(). Tab not found.'

test('Safari stackless extension messaging rejections do not send notices', () => {
  const { events, notices } = loadApplication(safariUserAgent)
  const reason = { name: 'Error', message: extensionMessage }
  events.dispatchEvent(Object.assign(new Event('unhandledrejection'), { reason }))

  assert.deepEqual(notices, [])
})

test('Safari rejections with the same message and original application frames still send a notice', () => {
  const { events, notices } = loadApplication(safariUserAgent)
  const stack = `updateMap@${applicationScript}:40:1100\nrefresh@${applicationScript}:40:1200`
  const reason = { name: 'Error', message: extensionMessage, stack }
  events.dispatchEvent(Object.assign(new Event('unhandledrejection'), { reason }))

  assert.equal(notices.length, 1)
  assert.equal(notices[0].errors[0].backtrace[0].function, 'updateMap')
})

test('Safari rejections with the same message and an original source location still send a notice', () => {
  const { events, notices } = loadApplication(safariUserAgent)
  const reason = { name: 'Error', message: extensionMessage, fileName: applicationScript, lineNumber: 42 }
  events.dispatchEvent(Object.assign(new Event('unhandledrejection'), { reason }))

  assert.equal(notices.length, 1)
  assert.equal(notices[0].errors[0].backtrace[0].file, applicationScript)
})

test('Safari window errors with the same message still send a notice', () => {
  const { notices, reportError } = loadApplication(safariUserAgent)
  reportError({ message: extensionMessage, filename: applicationScript, lineno: 42 })

  assert.equal(notices.length, 1)
  assert.equal(notices[0].context.windowError, true)
})

test('other stackless Safari rejections still send a notice', () => {
  const { events, notices } = loadApplication(safariUserAgent)
  const reason = { message: `Map initialization failed: ${extensionMessage}` }
  events.dispatchEvent(Object.assign(new Event('unhandledrejection'), { reason }))

  assert.equal(notices.length, 1)
  assert.equal(notices[0].errors[0].message, reason.message)
})

test('the same stackless rejection from Chrome still sends a notice', () => {
  const chromeUserAgent = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/142.0.0.0 Mobile/15E148 Safari/604.1'
  const { events, notices } = loadApplication(chromeUserAgent)
  events.dispatchEvent(Object.assign(new Event('unhandledrejection'), { reason: extensionMessage }))

  assert.equal(notices.length, 1)
  assert.equal(notices[0].errors[0].message, extensionMessage)
})

test('Safari rejections dispatched entirely from masked code do not send a notice', () => {
  const { events, notices } = loadApplication()
  const reason = { stack: safariRejectionStack.join('\n') }
  events.dispatchEvent(Object.assign(new Event('unhandledrejection'), { reason }))

  assert.deepEqual(notices, [])
})

test('Safari rejections with a visible caller are still reported', () => {
  const { events, notices } = loadApplication()
  const stack = [...safariRejectionStack, `initializeMaps@${applicationScript}:40:115000`].join('\n')
  const reason = { stack }
  events.dispatchEvent(Object.assign(new Event('unhandledrejection'), { reason }))

  assert.equal(notices.length, 1)
  assert.equal(notices[0].errors[0].message, '[object Object]')
})

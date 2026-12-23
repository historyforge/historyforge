const assert = require('node:assert/strict')
const { test } = require('node:test')
const vm = require('node:vm')
const { buildSync } = require('esbuild')

const code = buildSync({
  entryPoints: ['app/javascript/application.js'],
  bundle: true,
  platform: 'browser',
  format: 'iife',
  write: false,
  external: ['./js/*', './passkeys', './controllers', './loadMaps', '@hotwired/turbo-rails', '@airbrake/browser'],
}).outputFiles[0].text

function loadApplication(userAgent) {
  const mounts = new Set()
  const calls = []
  const document = new EventTarget()
  document.getElementById = id => (mounts.has(id) ? {} : null)
  document.querySelector = () => null
  document.querySelectorAll = () => []
  document.head = { querySelector: () => null }

  vm.runInNewContext(code, {
    document,
    navigator: { userAgent },
    window: new EventTarget(),
    require(name) {
      if (name !== './loadMaps') return {}

      return {
        async loadMaps() {
          calls.push('loadMaps')
          return {
            initializeForge: () => calls.push('initializeForge'),
            initializeMiniForge: () => calls.push('initializeMiniForge'),
          }
        },
      }
    },
  })

  return {
    mounts,
    calls,
    async dispatch(eventName) {
      document.dispatchEvent(new Event(eventName))
      await Promise.resolve()
    },
  }
}

test('a self-identified crawler never fetches the map bundle for MiniForge', async () => {
  const { mounts, calls, dispatch } = loadApplication('Mozilla/5.0 (compatible; Googlebot/2.1)')
  mounts.add('miniforge')

  await dispatch('DOMContentLoaded')
  await dispatch('turbo:load')

  assert.deepEqual(calls, [])
})

test('a browser initializes MiniForge on initial load and after Turbo navigation', async () => {
  const { mounts, calls, dispatch } = loadApplication('Mozilla/5.0 Chrome/130.0 Safari/537.36')
  mounts.add('miniforge')

  await dispatch('DOMContentLoaded')
  assert.deepEqual(calls, ['loadMaps', 'initializeForge', 'initializeMiniForge'])

  calls.length = 0
  mounts.clear()
  await dispatch('turbo:load')
  assert.deepEqual(calls, [])

  mounts.add('miniforge')
  await dispatch('turbo:load')
  assert.deepEqual(calls, ['loadMaps', 'initializeForge', 'initializeMiniForge'])
})

test('full Forge and kiosk still initialize for a self-identified crawler', async () => {
  const { mounts, calls, dispatch } = loadApplication('Mozilla/5.0 (compatible; Bingbot/2.0)')
  mounts.add('forge')

  await dispatch('turbo:load')

  assert.deepEqual(calls, ['loadMaps', 'initializeForge'])
})

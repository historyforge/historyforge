const { test } = require('node:test')
const assert = require('node:assert/strict')
const { buildSync } = require('esbuild')
const vm = require('node:vm')
const moduleUnderTest = { exports: {} }
const code = buildSync({
  entryPoints: ['app/javascript/miniforge/reducers.js'],
  bundle: true, platform: 'node', format: 'cjs', write: false,
}).outputFiles[0].text
vm.runInNewContext(code, { module: moduleUnderTest, exports: moduleUnderTest.exports })

test('repeated hover or click keeps the same building highlighted until leave', () => {
  const reduce = moduleUnderTest.exports.buildings
  let state = { highlighted: null }
  for (const id of [9227, 9227, 9227, 9228, null]) {
    state = reduce(state, { type: 'BUILDING_HIGHLIGHT', id })
    assert.equal(state.highlighted, id)
  }
})

test('a completed marker move updates the map center and preserves its selected overlay', () => {
  const reduce = moduleUnderTest.exports.layers
  const overlay = { id: 12 }
  const state = { center: { lat: 42.44, lng: -76.50 }, layer: overlay, opacity: 50 }
  const updated = reduce(state, { type: 'BUILDING_MOVED', point: { lat: 42.45, lon: -76.51 } })

  assert.equal(updated.center.lat, 42.45)
  assert.equal(updated.center.lng, -76.51)
  assert.equal(updated.layer, overlay)
  assert.equal(updated.opacity, 50)
  assert.equal(state.center.lat, 42.44)
})

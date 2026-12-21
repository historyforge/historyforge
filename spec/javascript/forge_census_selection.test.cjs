const { test } = require('node:test')
const assert = require('node:assert/strict')
const { buildSync } = require('esbuild')
const vm = require('node:vm')

test('restores a federal year and ignores stale filters after switching to a same-year jurisdiction', async () => {
  const requests = []
  const output = { exports: {} }
  const axios = { get: (url, options) => new Promise(resolve => requests.push({ url, options, resolve })) }
  const code = buildSync({
    stdin: { contents: "export * from './app/javascript/forge/actions'; export { search } from './app/javascript/forge/reducers/search'",
      resolveDir: process.cwd() },
    bundle: true, platform: 'node', format: 'cjs', external: ['axios'], write: false
  }).outputFiles[0].text
  const storage = new Map([['forgeSearch', '{"people":1910}']])
  const localStorage = {
    getItem: key => storage.get(key),
    setItem: (key, value) => storage.set(key, value)
  }
  vm.runInNewContext(code, { module: output, exports: output.exports, require: () => axios, window: { localStorage } })

  let search = {
    params: {},
    censuses: [
      { id: 'us_federal_1910', jurisdiction: 'us', year: 1910 },
      { id: 'us_ny_1910', jurisdiction: 'us-ny', year: 1910 }
    ]
  }
  const getState = () => ({ buildings: {}, search })
  const dispatch = action => {
    if (typeof action === 'function') return action(dispatch, getState)
    search = output.exports.search(search, action)
  }
  await dispatch(output.exports.forgeInit())
  assert.equal(search.census.id, 'us_federal_1910')
  assert.equal(requests[0].url, '/census/us/1910/advanced_search_filters.json')

  dispatch(output.exports.setCensus('us_ny_1910'))
  assert.equal(search.census.id, 'us_ny_1910')
  assert.equal(requests[2].url, '/census/us-ny/1910/advanced_search_filters.json')
  assert.equal(requests[3].options.params.census, 'us_ny_1910')
  assert.equal(requests[3].options.params.people, 1910)

  requests[2].resolve({ data: { filters: { state: {} } } })
  await new Promise(resolve => setImmediate(resolve))
  requests[0].resolve({ data: { filters: { federal: {} } } })
  await new Promise(resolve => setImmediate(resolve))
  assert.deepEqual(Object.keys(search.filters), ['state'])
  assert.equal(JSON.parse(storage.get('forgeSearch')).census, 'us_ny_1910')
})

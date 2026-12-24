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

  const buildingFilters = { name_cont: 'Foundry' }
  const buildingParams = output.exports.buildParams({ params: { s: buildingFilters } })
  assert.equal(buildingParams.s.name_cont, 'Foundry')
  assert.equal(buildingParams.s.lat_not_null, 1)
  assert.deepEqual(buildingFilters, { name_cont: 'Foundry' })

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

test('only carries navigation criteria on residents of the selected census', () => {
  const output = { exports: {} }
  const code = buildSync({
    entryPoints: ['app/javascript/forge/censusNavigation.js'],
    bundle: true, platform: 'node', format: 'cjs', external: ['axios'], write: false
  }).outputFiles[0].text
  vm.runInNewContext(code, { module: output, exports: output.exports, require })

  const { censusRecordURL } = output.exports
  const resident = { jurisdiction: 'us', year: 1910, id: 42 }
  const params = { s: { last_name_cont: 'Adams' }, summary_rows: { sex: 'value:Female' } }
  assert.equal(censusRecordURL(resident, { params }), '/census/us/1910/42')
  assert.equal(censusRecordURL(resident, { census: { jurisdiction: 'us-ny', year: 1910 }, params }), '/census/us/1910/42')
  assert.equal(censusRecordURL(resident, { census: { jurisdiction: 'us', year: 1920 }, params }), '/census/us/1910/42')

  const href = censusRecordURL(resident, { census: { jurisdiction: 'us', year: 1910 }, params })
  const url = new URL(href, 'https://historyforge.example')
  assert.equal(url.pathname, '/census/us/1910/42')
  assert.equal(url.searchParams.get('navigation[results]'), '1')
  assert.equal(url.searchParams.get('navigation[s][last_name_cont]'), 'Adams')
  assert.equal(url.searchParams.get('navigation[summary_rows][sex]'), 'value:Female')
})

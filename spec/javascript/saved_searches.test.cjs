const assert = require('node:assert/strict')
const { test } = require('node:test')
const vm = require('node:vm')
const { buildSync } = require('esbuild')

const code = buildSync({
  entryPoints: ['app/javascript/js/saved_searches.js'],
  format: 'cjs', write: false
}).outputFiles[0].text

test('new saved searches keep their criteria and sort while using the current column layout on replay', () => {
  const legacy = { name: 'Old search', url: '/people?f[]=age&s[last_name_eq]=Jones' }
  const storage = new Map([['saved_searches_people', JSON.stringify([legacy])]])
  const location = new URL('https://example.test/people?f=&f[]=age&f[name]=1&s[last_name_eq]=Jones&sort[0][colId]=age&sort[0][sort]=desc')
  const moduleStub = { exports: {} }
  vm.runInNewContext(code, {
    module: moduleStub, URL, CustomEvent, document: { location },
    window: {
      localStorage: { getItem: key => storage.get(key), setItem: (key, value) => storage.set(key, value) },
      dispatchEvent() {}
    },
    prompt: () => 'New search'
  })

  assert.equal(moduleStub.exports.default.for('people').add(), true)
  const searches = JSON.parse(storage.get('saved_searches_people'))
  assert.deepEqual(searches[0], legacy)
  const savedURL = new URL(searches[1].url)
  assert.deepEqual([...savedURL.searchParams], [
    ['s[last_name_eq]', 'Jones'],
    ['sort[0][colId]', 'age'],
    ['sort[0][sort]', 'desc'],
    ['results', '1']
  ])
})

test('saved census searches identify new and legacy URLs without conflating jurisdictions', () => {
  const moduleStub = { exports: {} }
  vm.runInNewContext(code, { module: moduleStub })
  const SavedSearches = moduleStub.exports.default
  const identity = path => {
    const result = SavedSearches.censusIdentity(new URL(path, 'https://example.test'))
    return result && [result.jurisdiction, result.year]
  }

  assert.deepEqual(identity('/census/search/1950?results=1'), ['us', '1950'])
  assert.deepEqual(identity('/census/1910?results=1'), ['us', '1910'])
  assert.deepEqual(identity('/census/us/1910/search?results=1'), ['us', '1910'])
  assert.deepEqual(identity('/census/us-ny/1910/search?results=1'), ['us-ny', '1910'])
  assert.deepEqual(identity('/archive/census/search/1910?results=1'), ['us', '1910'])
  assert.deepEqual(identity('/archive/census/us/1910/search?results=1'), ['us', '1910'])
  assert.equal(identity('/census/us/1910/123-some-record'), undefined)
})

const assert = require('node:assert/strict')
const { test } = require('node:test')
const vm = require('node:vm')
const { buildSync } = require('esbuild')

const code = buildSync({
  entryPoints: ['app/javascript/search/gridRequestURL.js'],
  format: 'cjs', write: false
}).outputFiles[0].text
const moduleStub = { exports: {} }
vm.runInNewContext(code, { module: moduleStub, URL })
const { gridRequestURL, readGridSort, writeGridSort } = moduleStub.exports

test('grid requests preserve field and filter parameters and replace the previous sort', () => {
  const url = gridRequestURL('https://example.test/people?f[]=name&f[]=birth&s[last_name_eq]=Jones&sort[0][colId]=age', {
    startRow: 100,
    endRow: 200,
    sortModel: [{ colId: 'name', sort: 'desc' }, { colId: 'birth', sort: 'asc' }]
  })
  assert.deepEqual(url.searchParams.getAll('f[]'), ['name', 'birth'])
  assert.equal(url.searchParams.get('s[last_name_eq]'), 'Jones')
  assert.equal(url.searchParams.get('from'), '100')
  assert.equal(url.searchParams.get('to'), '200')
  assert.equal(url.searchParams.get('sort[0][colId]'), 'name')
  assert.equal(url.searchParams.get('sort[0][sort]'), 'desc')
  assert.equal(url.searchParams.get('sort[1][colId]'), 'birth')
  assert.equal(url.searchParams.get('sort[1][sort]'), 'asc')
})

test('grid sorts round trip from legacy URL indexes and discard incomplete values', () => {
  const params = new URLSearchParams([
    ['sort[2][colId]', 'birth'],
    ['sort[2][sort]', 'DESC'],
    ['sort[4][colId]', 'name'],
    ['sort[4][sort]', 'asc'],
    ['sort[6][colId]', 'age'],
    ['sort[8][colId]', 'invalid'],
    ['sort[8][sort]', 'invalid']
  ])
  const sortModel = readGridSort(params)
  assert.deepEqual(Array.from(sortModel, ({ colId, sort }) => [colId, sort]), [
    ['birth', 'desc'], ['name', 'asc']
  ])
  writeGridSort(params, sortModel)
  assert.equal(params.get('sort[0][colId]'), 'birth')
  assert.equal(params.get('sort[1][sort]'), 'asc')
  assert.equal(params.has('sort[2][colId]'), false)
})

test('clearing a sort removes all old sort keys from filter submissions', () => {
  const form = new FormData()
  form.set('sort[0][colId]', 'birth')
  form.set('sort[0][sort]', 'asc')
  form.set('sort', '')
  form.set('s[last_name_eq]', 'Jones')
  writeGridSort(form, [])
  assert.deepEqual([...form.entries()], [['s[last_name_eq]', 'Jones']])
})

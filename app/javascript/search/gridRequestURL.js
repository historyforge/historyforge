export function gridRequestURL(location, { startRow, endRow, sortModel }) {
  const url = new URL(location)
  url.searchParams.set('from', startRow)
  url.searchParams.set('to', endRow)
  writeGridSort(url.searchParams, sortModel)
  return url
}

export function readGridSort(params) {
  const entries = new Map()
  for (const [name, value] of params) {
    const match = name.match(/^sort\[([^\[\]]+)\]\[(colId|sort)\]$/)
    if (!match) continue

    const [, index, property] = match
    if (!entries.has(index)) entries.set(index, {})
    entries.get(index)[property] = property === 'sort' ? value.toLowerCase() : value
  }
  return [...entries.values()].filter(({ colId, sort }) => colId && (sort === 'asc' || sort === 'desc'))
}

export function writeGridSort(params, sortModel) {
  for (const key of [...params.keys()]) {
    if (key === 'sort' || key.startsWith('sort[')) params.delete(key)
  }
  sortModel.forEach(({ colId, sort }, index) => {
    params.set(`sort[${index}][colId]`, colId)
    params.set(`sort[${index}][sort]`, sort)
  })
}

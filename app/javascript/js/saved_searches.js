const stores = new Map()

/** @typedef {{ name: string, url: string }} SavedSearch */

class SavedSearches {
  static for(kind) {
    if (!stores.has(kind)) stores.set(kind, new SavedSearches(kind))
    return stores.get(kind)
  }

  /** @param {SavedSearch} search */
  static urlFor(search) {
    try {
      const url = new URL(search.url, location.origin)
      return url.origin === location.origin && /^https?:$/.test(url.protocol) ? url : null
    } catch {
      return null
    }
  }

  /** @param {URL} url */
  static censusIdentity(url) {
    const canonical = url.pathname.match(/\/census\/([a-z][a-z0-9-]*)\/(\d{4})(?:\/(?:search\/?)?)?$/)
    if (canonical && canonical[1] !== 'search') return { jurisdiction: canonical[1], year: canonical[2] }

    const legacy = url.pathname.match(/\/census\/(?:search\/)?(\d{4})\/?$/)
    if (legacy) return { jurisdiction: 'us', year: legacy[1] }
  }

  constructor(thing) {
    this.what = thing
    this.key = `saved_searches_${thing}`
    const rawSearches = window.localStorage.getItem(this.key)
    this.searches = rawSearches ? JSON.parse(rawSearches) : []
  }

  get length() {
    return this.searches.length
  }

  find(name) {
    return this.searches.find(search => search.name === name)
  }

  findIndex(name) {
    return this.searches.findIndex(search => search.name === name)
  }

  add() {
    const name = prompt('Please name this search.')
    if (!name) return

    const url = new URL(document.location.href)
    for (const key of [...url.searchParams.keys()]) {
      if (key === 'f' || key.startsWith('f[')) url.searchParams.delete(key)
    }
    url.searchParams.set('results', '1')
    this.searches.push({ name, url: url.href })
    this.save()
    return true
  }

  remove(name) {
    const index = this.findIndex(name)
    if (index === -1) return
    this.searches.splice(index, 1)
    this.save()
  }

  visit(name) {
    const search = this.find(name)
    document.location = search.url
  }

  forEach(fn) {
    this.searches.forEach(search => fn(search))
  }

  filter(fn) {
    return this.searches.filter(search => fn(search))
  }

  save() {
    window.localStorage.setItem(this.key, JSON.stringify(this.searches))
    window.dispatchEvent(new CustomEvent(`searches:${this.what}`))
  }
}

export default SavedSearches

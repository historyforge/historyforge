class SearchStorage {
  params = null;
  CACHE_KEY = "forgeSearch";

  constructor() {
    try {
      const rawParams = window.localStorage.getItem(this.CACHE_KEY);
      if (rawParams) {
        this.params = JSON.parse(rawParams);
      }
    } catch (error) {
      console.error(error)
    }
  }

  save(params) {
    this.params = params;
    window.localStorage.setItem(this.CACHE_KEY, JSON.stringify(this.params));
  }

  reset() {
    this.params = null;
    window.localStorage.removeItem(this.CACHE_KEY);
  }

  setYear(year) {
    if (this.params?.year === year) {
      return;
    }

    this.save({ people: year, s: null });
  }
}

const searchStorage = new SearchStorage();

export const search = function (state = {}, action) {
  if (action.type === "FORGE_INIT") {
    return forgeInit(state);
  }

  if (action.type === 'FORGE_RESET') {
    return forgeReset(state);
  }

  if (action.type === 'FORGE_SET_YEAR') {
    return forgeSetYear(state, action)
  }

  if (action.type === 'FORGE_FILTERS_LOADED') {
    if (state.year !== action.year) return state

    return forgeFiltersLoaded(state, action)
  }

  if (action.type === 'FORGE_APPLY_FILTERS') {
    const params = { ...state.params, s: action.conditions }
    searchStorage.save({ people: state.year, s: params.s })
    return { ...state, params }
  }

  return state
}

function forgeInit(state) {
  if (state.params?.people || state.params?.buildings) {
    return state; // forgeFiltersLoaded will set the filters once they've loaded
  }

  const { params } = searchStorage;
  if (params?.people && !params?.buildings) {
    return { ...state, year: params.people, params };
  }
  return state;
}

function forgeReset(state) {
  searchStorage.reset();
  return { years: state.years, urls: state.urls, returnLink: state.returnLink, params: { f: [], s: [], people: null, year: null } }
}

function forgeSetYear(state, action) {
  searchStorage.setYear(action.year);
  const switchedYear = !!state.params?.people && Number(state.params.people) !== action.year
  const params = switchedYear ? { s: state.params.s } : state.params
  return { ...state, filters: switchedYear ? null : state.filters, year: action.year, switchedYear, params: { ...params, people: action.year } }
}

function forgeFiltersLoaded(state, action) {
  const { switchedYear, ...nextState } = state
  const params = { ...state.params }
  if (switchedYear) {
    const scopes = new Set(Object.values(action.filters).flatMap(config => Object.keys(config.scopes || {})))
    params.s = Object.fromEntries(Object.entries(params.s || {}).filter(([predicate]) => scopes.has(predicate)))
  }
  searchStorage.save({ people: state.year, s: params.s })
  return { ...nextState, params, filters: action.filters }
}

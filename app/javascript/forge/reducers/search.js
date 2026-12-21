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
}

const searchStorage = new SearchStorage();

export const search = function (state = {}, action) {
  if (action.type === "FORGE_INIT") {
    return forgeInit(state);
  }

  if (action.type === 'FORGE_RESET') {
    return forgeReset(state);
  }

  if (action.type === 'FORGE_SET_CENSUS') {
    return forgeSetCensus(state, action)
  }

  if (action.type === 'FORGE_FILTERS_LOADED') {
    if (state.census?.id !== action.censusId) return state

    return forgeFiltersLoaded(state, action)
  }

  if (action.type === 'FORGE_APPLY_FILTERS') {
    const params = { ...state.params, s: action.conditions }
    searchStorage.save({ people: state.year, census: state.census?.id, s: params.s })
    return { ...state, params }
  }

  return state
}

function forgeInit(state) {
  if (state.params?.people || state.params?.census || state.params?.buildings) {
    return state; // forgeFiltersLoaded will set the filters once they've loaded
  }

  const { params } = searchStorage;
  if ((params?.census || params?.people) && !params?.buildings) {
    return { ...state, params };
  }
  return state;
}

function forgeReset(state) {
  searchStorage.reset();
  return { censuses: state.censuses, returnLink: state.returnLink, params: { f: [], s: [], people: null, year: null } }
}

function forgeSetCensus(state, { census }) {
  const previousId = state.census?.id || state.params?.census
  const previousYear = Number(state.params?.people)
  const switchedCensus = previousId
    ? previousId !== census?.id
    : !!previousYear && (previousYear !== census?.year || census?.jurisdiction !== 'us')
  const params = switchedCensus ? { s: census ? state.params?.s : null } : state.params
  searchStorage.save({ people: census?.year, census: census?.id, s: params?.s })
  return { ...state, census, filters: switchedCensus ? null : state.filters, year: census?.year, switchedCensus,
    params: { ...params, people: census?.year, census: census?.id } }
}

function forgeFiltersLoaded(state, action) {
  const { switchedCensus, ...nextState } = state
  const params = { ...state.params }
  if (switchedCensus) {
    const scopes = new Set(Object.values(action.filters).flatMap(config => Object.keys(config.scopes || {})))
    params.s = Object.fromEntries(Object.entries(params.s || {}).filter(([predicate]) => scopes.has(predicate)))
  }
  searchStorage.save({ people: state.year, census: state.census?.id, s: params.s })
  return { ...nextState, params, filters: action.filters }
}

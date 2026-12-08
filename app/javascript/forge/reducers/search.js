import isValuelessPredicate from '../../search/isValuelessPredicate'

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
    return forgeFiltersLoaded(state, action)
  }

  if (action.type === 'FORGE_ADD_FILTER') {
    return forgeAddFilter(state, action)
  }

  if (action.type === 'FORGE_REMOVE_FILTER') {
    return forgeRemoveFilter(state, action)
  }

  if (action.type === 'FORGE_SET_FILTER') {
    return forgeSetFilter(state, action)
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
  return { years: state.years, returnLink: state.returnLink, params: { f: [], s: [], people: null, year: null } }
}

function forgeSetYear(state, action) {
  searchStorage.setYear(action.year);
  const switchedYear = !!state.params?.people && Number(state.params.people) !== action.year
  const params = switchedYear ? { s: state.params.s } : state.params
  return { ...state, year: action.year, switchedYear, params: { ...params, people: action.year } }
}

function forgeFiltersLoaded(state, action) {
  const { switchedYear, ...nextState } = state
  const current = buildFilters(action.filters, state.params?.s || {})
  const params = { ...state.params }
  if (switchedYear) {
    params.s = Object.fromEntries(Object.values(current).map(({ predicate, criteria }) => [predicate, criteria]))
  }
  searchStorage.save({ people: state.year, s: params.s })
  return { ...nextState, current, params, filters: action.filters }
}

function forgeAddFilter(state, action) {
  const current = state.current || {}
  const scopes = Object.keys(state.filters[action.filter].scopes)
  current[action.filter] = { field: action.filter, predicate: scopes[0], criteria: null }
  return { ...state, current }
}

function forgeRemoveFilter(state, action) {
  const current = { ...state.current }
  delete current[action.filter]
  return { ...state, current, params: updateParams(state, action.filter) }
}

function forgeSetFilter(state, action) {
  const current = { ...state.current }
  const criteria = isValuelessPredicate(action.predicate) ? "1" : action.criteria;
  current[action.field] = { field: action.field, predicate: action.predicate, criteria }
  return { ...state, current, d: new Date().getTime(), params: updateParams(state, action.field, current[action.field]) }
}

function updateParams(state, field, filter) {
  const params = { ...state.params, s: { ...state.params?.s } }
  const previous = state.current?.[field]
  if (previous) delete params.s[previous.predicate]
  if (filter) params.s[filter.predicate] = state.filters[field].type === 'boolean' ? 1 : filter.criteria
  searchStorage.save({ people: state.year, s: params.s })
  return params
}

function buildFilters(filters, params) {
  const current = {}
  Object.keys(params).forEach(predicate => {
    Object.keys(filters).forEach(key => {
      const filter = filters[key]
      if (filter.scopes && filter.scopes[predicate]) {
        current[key] = { field: key, predicate: predicate, criteria: params[predicate] }
      }
    })
  })
  return current
}

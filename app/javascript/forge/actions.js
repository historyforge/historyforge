import axios from 'axios'

export const highlight = (id) => dispatch => {
  dispatch({ type: 'BUILDING_HIGHLIGHT', id })
}

export const forgeInit = () => async (dispatch, getState) => {
  await dispatch({ type: "FORGE_INIT" });
  if (getState().search.params.buildings) {
    dispatch(load());
  } else {
    dispatch(setCensus());
  }
}

export const setCensus = (censusId) => (dispatch, getState) => {
  const { censuses = [], params } = getState().search
  const selectedId = censusId ?? params?.census
  const census = selectedId !== undefined && selectedId !== null
    ? censuses.find(candidate => candidate.id === selectedId)
    : censuses.find(candidate => candidate.jurisdiction === 'us' && candidate.year === Number(params?.people))

  dispatch({ type: 'FORGE_SET_CENSUS', census })
  if (census) dispatch(loadFilters(census))
  dispatch(load())
}

let searchTimeout
export const searchTerm = (term) => async (dispatch) => {
  clearTimeout(searchTimeout)
  searchTimeout = setTimeout(() => {
    dispatch({ type: 'FORGE_RESET' })
    axios.get('/search/buildings.json', { params: { term, unpaged: true } }).then(json => {
      dispatch({ type: 'BUILDING_LOADED', buildings: json.data })
    })
  }, term === '' ? 1000 : 200)
}

export const getBuildingsNearMe = ({ latitude, longitude }) => async (dispatch, getState) => {
  const near = `${latitude}+${longitude}`;
  const qs = buildParams(getState().search || {});
  const params = {
    ...qs,
    photos: getState().buildings.photoMode ? "1" : undefined,
    near
  };
  const json = await axios.get('/forge/buildings.json', { params })
  if (typeof json.data === 'string') { json.data = JSON.parse(json.data) }
  dispatch({ type: 'FORGE_FOCUS', buildings: json.data.buildings })
}

export const togglePhotos = () => (dispatch, getState) => {
  dispatch({ type: 'FORGE_PHOTOS', enabled: !getState().buildings.photoMode })
  dispatch(load())
}

let loadSequence = 0
export const load = () => async (dispatch, getState) => {
  const sequence = ++loadSequence
  const photoMode = !!getState().buildings.photoMode
  const qs = getState().search || {}
  dispatch({ type: 'BUILDINGS_LOADING' })
  try {
    const json = await axios.get('/forge/buildings.json', {
      params: { ...buildParams(qs), photos: photoMode ? '1' : undefined }
    })
    if (typeof json.data === 'string') { json.data = JSON.parse(json.data) }
    if (sequence !== loadSequence) return
    dispatch({ type: 'BUILDING_LOADED', ...json.data, photoMode })
  } catch (error) {
    if (sequence === loadSequence) dispatch({ type: 'BUILDINGS_FAILED' })
  }

}

export const reset = () => async (dispatch, getState) => {
  console.log("Resetting the Forge")
  await dispatch({ type: "FORGE_RESET" });
  return load()(dispatch, getState);
}

export const resetMap = () => async (dispatch) => {
  return dispatch({ type: "LAYERS_RESET" });
}

export const select = id => async (dispatch, getState) => {
  const url = `/forge/buildings/${id}.json`
  const json = await axios.get(url, { params: buildParams(getState().search) })
  dispatch({ type: 'BUILDING_SELECTED', building: json.data })
}

export const address = (id) => async dispatch => {
  const url = `/forge/buildings/${id}/address.json`
  const json = await axios.get(url)
  dispatch({ type: 'BUILDING_ADDRESS_LOADED', address: json.data })
}

export const deAddress = () => dispatch => {
  dispatch({ type: 'BUILDING_ADDRESS_REMOVE' })
}

export const moveBuilding = point => async dispatch => {
  configureAxios()
  const url = document.location.pathname + '.json'
  await axios.patch(url, { building: point })
  dispatch({ type: 'BUILDING_MOVED', point })
}

const loadFilters = (census) => async dispatch => {
  const { id, jurisdiction, year } = census
  const json = await axios.get(`/census/${jurisdiction}/${year}/advanced_search_filters.json`)
  dispatch({ type: 'FORGE_FILTERS_LOADED', ...json.data, censusId: id })
}

const buildParams = function (search) {
  const params = { s: {} }
  const year = search?.year || search?.params?.people
  if (year) {
    params.people = year
    params.census = search.census?.id || search.params?.census
    params.peopleParams = search.params?.s
    params.peopleScope = search.params?.scope
    params.summary_rows = search.params?.summary_rows
  } else if (search?.params?.s) {
    params.s = search.params.s
  }
  params.s.lat_not_null = 1
  return params
}

const configureAxios = () => {
  axios.defaults.headers.common['X-CSRF-TOKEN'] = document.querySelector('[name=csrf-token]').getAttribute('content')
}

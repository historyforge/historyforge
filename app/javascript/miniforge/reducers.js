export const layers = function(state = {}, action) {
  if (action.type === 'BUILDING_MOVED') {
    return { ...state, center: { lat: action.point.lat, lng: action.point.lon } }
  }

  if (action.type === 'LAYER_TOGGLE') {
    const layerId = parseInt(action.id, 10)
    const layer = state.layers.find(item => item.id === layerId)
    return { ...state, layer }
  }

  if (action.type === 'LAYER_OPACITY') {
    return { ...state, opacity: action.opacity }
  }

  return state
}

export const buildingTypes = function(state = {}, action) {
  return state
}

export const buildings = function(state = {}, action) {
  if (action.type === 'BUILDING_HIGHLIGHT') {
    return {
      ...state,
      highlighted: action.id
    }
  }

  if (action.type === 'BUILDING_SELECTED') {
    const { building } = action
    return { ...state, building, highlight: action.building.id }
  }

  return state
}

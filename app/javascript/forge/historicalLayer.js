import L from 'leaflet'

export default function loadHistoricalLayer(map, layer) {
  // Keep historical maps above either basemap, including after layer switches.
  if (!map.getPane('historicalMaps')) {
    map.createPane('historicalMaps').style.zIndex = 250
  }
  const options = { pane: 'historicalMaps', opacity: 1, maxZoom: 22 }
  // Preserve the entire XYZ template, including MapWarper's publication revision.
  if (layer.url.split('?')[0].endsWith('/{z}/{x}/{y}.png')) {
    return L.tileLayer(layer.url, options)
  }

  // Leaflet supplies GetMap parameters even when the editor pasted GetCapabilities.
  return L.tileLayer.wms(layer.url.split('?')[0], {
    ...options,
    layers: layer.layers_param ?? 'image',
    format: 'image/png',
    transparent: true,
    version: '1.1.1',
  })
}

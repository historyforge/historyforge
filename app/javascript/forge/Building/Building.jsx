import React, { useEffect, useState } from 'react'
import { useDispatch } from 'react-redux'
import ForgeModal from '../ForgeModal'
import PlaceView from '../PlaceView'

export const BuildingModal = ({ building, kiosk }) => {
  const dispatch = useDispatch()
  const [recordUrl, setRecordUrl] = useState(null)
  const [title, setTitle] = useState('Loading place…')
  const [trail, setTrail] = useState([])
  useEffect(() => { setTrail(building ? [building.id] : []) }, [building?.id])
  const placeId = trail[trail.length - 1]
  return <ForgeModal open={!!building} onClose={() => dispatch({ type: 'BUILDING_DESELECT' })} title={title} recordUrl={recordUrl}>
    {trail.length > 1 && <button className="btn btn-light mb-3" onClick={() => setTrail(current => current.slice(0, -1))}>← Back to previous place</button>}
    {placeId && <PlaceView kiosk={kiosk} onRecord={setRecordUrl} onTitle={setTitle} key={placeId} id={placeId} selectedBuilding={building?.id === placeId ? building : undefined} onNavigate={path => setTrail(current => [...current, path.split('/').pop()])} />}
  </ForgeModal>
}

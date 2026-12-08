import axios from 'axios'
import React from 'react'
import { useSelector } from 'react-redux'

export function censusViewURL(year, params, summary = false) {
  const { s, scope, summary_rows, facet, order } = params || {}
  return axios.getUri({
    url: summary ? `/census/${year}/summary` : `/census/${year}`,
    params: { s, scope, summary_rows, facet: facet || (summary ? 'race' : undefined), order,
      f: summary ? undefined : params?.f, results: summary ? undefined : '1' }
  })
}

export default function CensusViews() {
  const { year, params, years, summariesEnabled } = useSelector(state => state.search)
  const censusYear = year || Number(params?.people)
  if (!years.includes(censusYear)) return null

  return (
    <nav className="mb-2" aria-label="Census views">
      <div className="btn-group btn-group-sm">
        <a href={censusViewURL(censusYear, params)} className="btn btn-light">List</a>
        <span className="btn btn-secondary" aria-current="page">Map</span>
        {summariesEnabled && (
          <a href={censusViewURL(censusYear, params, true)} className="btn btn-light">Summary</a>
        )}
      </div>
    </nav>
  )
}

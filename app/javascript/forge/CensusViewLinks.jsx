import axios from 'axios'
import React from 'react'
import { useSelector } from 'react-redux'

function censusViewURL(year, params, summary = false) {
  const { s, scope, summary_rows, facet, order } = params || {}
  return axios.getUri({
    url: summary ? `/census/${year}/summary` : `/census/${year}`,
    params: { s, scope, summary_rows, facet: facet || (summary ? 'race' : undefined), order,
      f: summary ? undefined : params?.f, results: summary ? undefined : '1' }
  })
}

export default function CensusViewLinks({ className }) {
  const { year, params, years } = useSelector(state => state.search)
  const censusYear = year || Number(params?.people)
  if (!years.includes(censusYear)) return null

  return (
    <div className="btn-group" role="group" aria-label="Census view">
      <a href={censusViewURL(censusYear, params)} className={className}>List</a>
      <span className="btn btn-primary active" aria-current="page">Map</span>
      <a href={censusViewURL(censusYear, params, true)} className={className}>Summary</a>
    </div>
  )
}

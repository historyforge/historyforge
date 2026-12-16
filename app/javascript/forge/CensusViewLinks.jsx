import axios from 'axios'
import React from 'react'

function censusViewURL(year, params, summary = false) {
  const { s, scope, summary_rows, facet, split_by, chart_mode, order } = params || {}
  return axios.getUri({
    url: summary ? `/census/${year}/summary` : `/census/${year}`,
    params: { s, scope, summary_rows, facet: facet || (summary ? 'race' : undefined), split_by, chart_mode, order,
      f: summary ? undefined : params?.f, results: summary ? undefined : '1' }
  })
}

export default function CensusViewLinks({ year, params }) {
  return (
    <div className="d-flex flex-wrap gap-2 my-2">
      <a href={censusViewURL(year, params)} className="btn btn-sm btn-light">View matching records</a>
      <a href={censusViewURL(year, params, true)} className="btn btn-sm btn-light">Summarize these records</a>
    </div>
  )
}

import axios from 'axios'
import React from 'react'

function censusViewURL(url, params, summary = false) {
  const { s, scope, summary_rows, facet, split_by, chart_mode, order } = params || {}
  return axios.getUri({
    url,
    params: { s, scope, summary_rows, facet: facet || (summary ? 'race' : undefined), split_by, chart_mode, order,
      f: summary ? undefined : params?.f, results: summary ? undefined : '1' }
  })
}

export default function CensusViewLinks({ urls, params }) {
  return (
    <div className="d-flex flex-wrap gap-2 my-2">
      <a href={censusViewURL(urls.search, params)} className="btn btn-sm btn-light">View matching records</a>
      <a href={censusViewURL(urls.summary, params, true)} className="btn btn-sm btn-light">Summarize these records</a>
    </div>
  )
}

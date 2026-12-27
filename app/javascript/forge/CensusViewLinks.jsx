import React from 'react'
import { censusViewURL } from './censusNavigation'

export default function CensusViewLinks({ urls, params }) {
  return (
    <div className="d-flex flex-wrap gap-2 my-2">
      <a href={censusViewURL(urls.search, params)} className="btn btn-sm btn-light">View matching records</a>
      {urls.summary && (
        <a href={censusViewURL(urls.summary, params, true)} className="btn btn-sm btn-light">Summarize these records</a>
      )}
    </div>
  )
}

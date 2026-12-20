import CensusViewLinks from '../CensusViewLinks'
import React from 'react'
import { connect } from 'react-redux'
import YearButtons from './YearButtons'
import FilterEditor from './FilterEditor'

import { load, setCensus, reset } from '../actions'

const CensusSearch = ({ kiosk, censuses, census, setCensus, filters, message, params, returnLink, applyFilters, reset }) => (
    <div className="pt-3 pb-1">
        <h3>Search HistoryForge</h3>
        {returnLink && <p className="small"><a href={returnLink.href}>{returnLink.label}</a></p>}
        <YearButtons censuses={censuses} census={census} setCensus={setCensus} />
        {filters && <FilterEditor filters={filters} conditions={params?.s} applyFilters={applyFilters} />}
        {Object.entries(params?.summary_rows || {}).map(([field, value]) => (
            <div key={field} className="small mb-2">
                {filters?.[field]?.label || field}: {value.startsWith('value:') ? value.slice(6) :
                  ({ blank: 'Blank', unknown: 'Unknown', outside_range: 'Outside the chart range' })[value]}
            </div>
        ))}
        {message && <div className="mt-2 alert alert-info">{message}</div>}
        {!kiosk && census && <CensusViewLinks urls={census} params={params} />}
        {census && <button className="btn btn-sm btn-info w-100" type="button" onClick={reset}>RESET</button>}
    </div>
)

const mapStateToProps = state => ({ ...state.search, message: state.buildings.message })
const actions = {
  reset,
  setCensus,
  applyFilters: conditions => dispatch => {
    dispatch({ type: 'FORGE_APPLY_FILTERS', conditions })
    dispatch(load())
  }
}

export default connect(mapStateToProps, actions)(CensusSearch)

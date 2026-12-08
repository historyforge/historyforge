import CensusViewLinks from '../CensusViewLinks'
import React, { useState } from 'react'
import { connect } from 'react-redux'
import YearButtons from './YearButtons'
import AddFilter from './AddFilter'
import Filters from './Filters'

import { load, setYear, reset } from '../actions'

const CensusSearch = (props) => {
  const [open, setOpen] = useState(null)

  const { years, year, setYear, filters, current, message, params, returnLink } = props

  const add = (value) => {
    props.addFilter(value)
    setOpen(value)
  }

  const remove = (value) => {
    props.removeFilter(value)
    setOpen(null)
    props.load()
  }

  const set = (field, predicate, criteria) => {
    props.setFilter(field, predicate, criteria)
  }

  const search = () => {
    setOpen(null)
    props.load()
  }

  return (
        <div className="pt-3 pb-1">
            <h3>Search HistoryForge</h3>
            {returnLink && <p className="small"><a href={returnLink.href}>{returnLink.label}</a></p>}
            <YearButtons years={years} year={year} setYear={setYear} />
            <AddFilter filters={filters} addFilter={add} />
            <Filters current={current}
                     setOpen={(key) => setOpen(key)}
                     open={open}
                     filters={filters}
                     close={() => setOpen(null)}
                     search={search}
                     setFilter={set}
                     remove={(key) => remove(key)}
            />
            {Object.entries(params?.summary_rows || {}).map(([field, value]) => (
                <div key={field} className="small mb-2">
                    {filters?.[field]?.label || field}: {value.startsWith('value:') ? value.slice(6) :
                      ({ blank: 'Blank', unknown: 'Unknown', outside_range: 'Outside the chart range' })[value]}
                </div>
            ))}
            {message && <div className="mt-2 alert alert-info">{message}</div>}
            {!props.kiosk && years.includes(year) && <CensusViewLinks year={year} params={params} />}
            {year && (
                <div className="btn-group w-100" role="group">
                    <button className="btn btn-sm btn-info" type="button" onClick={props.reset}>RESET</button>
                </div>
            )}
        </div>
  )
}

const mapStateToProps = state => {
  return { ...state.search, message: state.buildings.message }
}

const actions = {
  load,
  reset,
  setYear,
  addFilter: (filter) => ({ type: 'FORGE_ADD_FILTER', filter }),
  removeFilter: (filter) => ({ type: 'FORGE_REMOVE_FILTER', filter }),
  setFilter: (field, predicate, criteria) => ({ type: 'FORGE_SET_FILTER', field, predicate, criteria })
}

const Component = connect(mapStateToProps, actions)(CensusSearch)

export default Component

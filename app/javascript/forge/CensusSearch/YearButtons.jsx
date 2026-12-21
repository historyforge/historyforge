import React from 'react'

const YearButtons = ({ censuses, setCensus, census }) => {
    if (!censuses) return null;
    const handleChange = (e) => {
        const value = e.target.value;
        setCensus(value)
    }
    return (
        <select value={census?.id || ''} onChange={handleChange} className="form-control mb-1">
            <option value="">Select a year to search</option>
            {censuses.map(({ id, year, jurisdiction, name }) => (
                <option key={id} value={id}>{jurisdiction === 'us' ? year : name}</option>
            ))}
        </select>
    )
}

export default YearButtons

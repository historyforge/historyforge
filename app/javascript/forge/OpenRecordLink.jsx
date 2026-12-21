import React from 'react'

export default function OpenRecordLink({ href, children }) {
  return href ? <a className="forge-open-record" href={href} target="_blank" rel="noopener noreferrer" data-forge-exit="true">{children} <span aria-hidden="true">↗</span><span className="visually-hidden"> (new tab)</span></a> : null
}

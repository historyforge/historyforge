import OpenRecordLink from './OpenRecordLink'
import PlaceView from './PlaceView'
import React, { createContext, useContext, useEffect, useLayoutEffect, useRef, useState } from 'react'
import { createPortal } from 'react-dom'
import { openDialog } from './openDialog'

const RecordContext = createContext(null)

export function RecordLink({ href, children, ...props }) {
  const open = useContext(RecordContext)
  return <a {...props} href={href} onClick={event => { event.preventDefault(); open(href) }}>{children}</a>
}

// Record pages have their own Forge views. Other kiosk links open the ordinary page in the dialog.
function embeddedPath(path) {
  const census = /^\/census\/(?:(?<jurisdiction>[a-z0-9-]+)\/)?(?<year>\d{4})\/(?<record>\d+(?:-[a-z0-9-]+)?)$/.exec(path)
  if (census) {
    const { jurisdiction = 'us', year, record } = census.groups
    return `/forge/census/${jurisdiction}/${year}/${record}`
  }

  if (/^\/(people\/\d+|(?:(?:people|buildings)\/\d+\/)?photographs\/\d+)$/.test(path)) return `/forge${path}`
  return path
}

export function RecordProvider({ children, kiosk }) {
  const [recordUrl, setRecordUrl] = useState(null)
  const [placeTitle, setPlaceTitle] = useState('Loading place…')
  const [history, setHistory] = useState([])
  const [openSequence, setOpenSequence] = useState(0)
  const [loading, setLoading] = useState(true)
  const dialog = useRef(null)
  const active = history.length > 0
  const url = history[history.length - 1]
  const pathname = url?.split(/[?#]/, 1)[0]
  const placeId = pathname?.match(/^\/buildings\/(\d+)$/)?.[1]
  const open = path => {
    const next = new URL(path, window.location.origin)
    if (next.origin !== window.location.origin) return
    setLoading(true)
    setOpenSequence(current => current + 1)
    setHistory(current => [...current, next.pathname + next.search + next.hash])
  }

  useLayoutEffect(() => {
    if (!active) return
    return openDialog(dialog.current)
  }, [active, openSequence])

  const connectFrame = event => {
    setLoading(false)
    const doc = event.currentTarget.contentDocument
    if (!doc) return

    const hideSiteControls = () => {
      doc.getElementById('main-header')?.remove()
      doc.getElementById('passkeyPromptModal')?.remove()
    }
    hideSiteControls()
    doc.addEventListener('turbo:load', hideSiteControls)
    doc.addEventListener('click', event => {
      const link = event.target.closest('a[href]')
      if (!link || link.matches('[data-forge-exit], [href^="#"], [data-bs-toggle], [data-turbo-method], [data-method]')) return

      event.preventDefault()
      event.stopImmediatePropagation()
      open(link.href)
    }, true)
    doc.addEventListener('keydown', event => {
      if (event.key !== 'Escape' || event.defaultPrevented) return

      event.preventDefault()
      setHistory([])
    })
  }

  useEffect(() => {
    if (!kiosk) return

    const navigate = event => {
      const link = event.target.closest('a[href]')
      if (!link || link.hasAttribute('data-forge-exit') || link.getAttribute('href').startsWith('#')) return
      const destination = new URL(link.href)
      if (destination.origin !== window.location.origin || /\/(forge|kiosk)\/?$/.test(destination.pathname)) return
      event.preventDefault()
      event.stopImmediatePropagation()
      open(destination.href)
    }
    document.addEventListener('click', navigate, true)
    return () => document.removeEventListener('click', navigate, true)
  }, [kiosk])

  return <RecordContext.Provider value={open}>
    {children}
    {active && createPortal(<dialog ref={dialog} className="forge-record-overlay" aria-label="Record details"
      onCancel={event => { event.preventDefault(); setHistory([]) }}>
      <header>
        <button type="button" className="btn btn-light" disabled={history.length < 2}
          onClick={() => { setLoading(true); setHistory(current => current.slice(0, -1)) }}>Back</button>
        <div><h2>{placeId ? placeTitle : loading ? 'Loading…' : 'Explore HistoryForge'}</h2>{placeId && <OpenRecordLink href={recordUrl}>View full building record</OpenRecordLink>}</div>
        <button type="button" className="forge-photo-close" aria-label="Close" onClick={() => setHistory([])} autoFocus><span aria-hidden="true">×</span></button>
      </header>
      {placeId ? <div className="forge-overlay-content" key={placeId}><PlaceView onRecord={setRecordUrl} onTitle={setPlaceTitle} id={placeId} onNavigate={open} kiosk={kiosk} /></div> : <iframe key={url} src={embeddedPath(pathname) + url.slice(pathname.length)} title="HistoryForge record" onLoad={connectFrame}
        sandbox="allow-same-origin allow-scripts allow-forms allow-popups allow-popups-to-escape-sandbox" />}
    </dialog>, document.body)}
  </RecordContext.Provider>
}

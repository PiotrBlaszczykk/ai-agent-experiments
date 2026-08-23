import { useEffect, useMemo, useState } from 'react'

const FILTERS = [
  { type: 'model_thinks', label: 'Thinks', short: 'T' },
  { type: 'model_says', label: 'Says', short: 'S' },
  { type: 'model_does', label: 'Does', short: 'D' },
]

const CONTEXT_TABS = [
  { type: 'agents_md', label: 'AGENTS.md', short: 'A' },
  { type: 'prompt', label: 'Prompt', short: 'P' },
]

function number(value) {
  return typeof value === 'number' ? new Intl.NumberFormat('en-US').format(value) : '—'
}

function duration(value) {
  if (typeof value !== 'number') return '—'
  const minutes = Math.floor(value / 60)
  const seconds = Math.round(value % 60)
  return minutes ? `${minutes}m ${seconds}s` : `${seconds}s`
}

function eventText(event) {
  if (event.type === 'model_thinks') return event.model_thinks || ''
  if (event.type === 'model_says') return event.model_says || ''
  return JSON.stringify(event.model_does || {})
}

function elapsed(timestamp, start) {
  if (!timestamp || !start) return `#${String(timestamp || '').padStart(2, '0')}`
  const delta = Math.max(0, new Date(timestamp).getTime() - start)
  const totalSeconds = Math.floor(delta / 1000)
  const minutes = Math.floor(totalSeconds / 60)
  const seconds = totalSeconds % 60
  return `+${String(minutes).padStart(2, '0')}:${String(seconds).padStart(2, '0')}`
}

function JsonBlock({ label, value }) {
  if (value === null || value === undefined || value === '') return null
  const text = typeof value === 'string' ? value : JSON.stringify(value, null, 2)
  return (
    <details className="payload">
      <summary>{label}</summary>
      <pre>{text}</pre>
    </details>
  )
}

function DiffView({ diff, matchesBaseline }) {
  if (matchesBaseline || !diff) {
    return (
      <div className="identical-state">
        <span>✓</span>
        <div>
          <strong>No changes</strong>
          <p>This file is identical to the baseline.</p>
        </div>
      </div>
    )
  }

  let oldLine = 0
  let newLine = 0
  const rows = diff.replace(/\n$/, '').split('\n').map((line, index) => {
    let kind = 'context'
    let oldNumber = ''
    let newNumber = ''

    if (line.startsWith('@@')) {
      kind = 'range'
      const match = line.match(/@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@/)
      if (match) {
        oldLine = Number(match[1])
        newLine = Number(match[2])
      }
    } else if (line.startsWith('---') || line.startsWith('+++')) {
      kind = 'file'
    } else if (line.startsWith('+')) {
      kind = 'addition'
      newNumber = newLine++
    } else if (line.startsWith('-')) {
      kind = 'removal'
      oldNumber = oldLine++
    } else {
      oldNumber = oldLine++
      newNumber = newLine++
    }

    return { line, kind, oldNumber, newNumber, key: `${index}-${line}` }
  })

  return (
    <div className="diff-view" role="table" aria-label="Document changes against baseline">
      {rows.map((row) => (
        <div className={`diff-row ${row.kind}`} role="row" key={row.key}>
          <span className="line-number" role="cell">{row.oldNumber}</span>
          <span className="line-number" role="cell">{row.newNumber}</span>
          <code role="cell">{row.line || ' '}</code>
        </div>
      ))}
    </div>
  )
}

function DocumentViewer({ type, context, runId }) {
  const [mode, setMode] = useState(type === 'prompt' ? 'file' : 'diff')
  const document = context?.[type]
  const title = type === 'agents_md' ? 'AGENTS.md' : 'prompt.txt'
  if (!document) return <EmptyState>This run has no aggregated {title}.</EmptyState>

  return (
    <section className="document-viewer">
      <header className="document-header">
        <div>
          <p className="eyebrow">Run context · {runId}</p>
          <h2>{title}</h2>
          <p>
            <span>{document.baseline_file}</span>
            <b>→</b>
            <span>{document.file}</span>
          </p>
        </div>
        <div className="document-controls">
          <span className={`match-badge ${document.matches_baseline ? 'matching' : 'changed'}`}>
            {document.matches_baseline ? 'Identical to baseline' : 'Changed from baseline'}
          </span>
          <div className="mode-switch" aria-label={`${title} display mode`}>
            <button className={mode === 'diff' ? 'active' : ''} onClick={() => setMode('diff')}>Diff</button>
            <button className={mode === 'file' ? 'active' : ''} onClick={() => setMode('file')}>Full file</button>
          </div>
        </div>
      </header>

      {mode === 'diff' ? (
        <DiffView diff={document.diff} matchesBaseline={document.matches_baseline} />
      ) : (
        <pre className="document-source">{document.content || 'The file is empty.'}</pre>
      )}
    </section>
  )
}

function TimelineEvent({ event, start }) {
  const config = FILTERS.find((item) => item.type === event.type)
  const action = event.model_does
  const hasBadExit = typeof action?.exit_code === 'number' && action.exit_code !== 0
  return (
    <article className={`event-card ${event.type}`}>
      <div className="event-rail">
        <span className="event-dot">{config?.short}</span>
        <span className="event-time" title={event.timestamp_utc || ''}>
          {elapsed(event.timestamp_utc, start)}
        </span>
      </div>
      <div className="event-body">
        <div className="event-heading">
          <span>{config?.label}</span>
          {event.request_number ? <em>request {event.request_number}</em> : null}
          {action?.tool ? <em>{action.tool}</em> : null}
          {hasBadExit ? <strong>exit {action.exit_code}</strong> : null}
        </div>
        {event.model_thinks ? <p className="thought">{event.model_thinks}</p> : null}
        {event.model_says ? <div className="message">{event.model_says}</div> : null}
        {action ? (
          <div className="action">
            <p>{action.action}</p>
            <div className="action-meta">
              <span className={hasBadExit ? 'bad-status' : ''}>{action.status}</span>
              {typeof action.duration_ms === 'number' ? <span>{action.duration_ms} ms</span> : null}
            </div>
            <JsonBlock label="Input" value={action.input} />
            <JsonBlock label="Output" value={action.output} />
            <JsonBlock label="Error" value={action.error} />
          </div>
        ) : null}
      </div>
    </article>
  )
}

function EmptyState({ children }) {
  return <div className="empty-state">{children}</div>
}

export default function App() {
  const [manifest, setManifest] = useState(null)
  const [activeExperiment, setActiveExperiment] = useState('')
  const [activeRun, setActiveRun] = useState('')
  const [run, setRun] = useState(null)
  const [filters, setFilters] = useState(() => new Set(FILTERS.map((item) => item.type)))
  const [contextView, setContextView] = useState('')
  const [query, setQuery] = useState('')
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')

  async function loadManifest(preserveSelection = true) {
    setError('')
    const response = await fetch('/api/experiments')
    const payload = await response.json()
    if (!response.ok) throw new Error(payload.hint || payload.error || 'Could not load experiments.')
    setManifest(payload)
    const existing = preserveSelection
      ? payload.experiments.find((item) => item.name === activeExperiment)
      : null
    const experiment = existing || payload.experiments[0]
    setActiveExperiment(experiment?.name || '')
    const existingRun = experiment?.runs.find((item) => item.run_id === activeRun)
    setActiveRun(existingRun?.run_id || experiment?.runs[0]?.run_id || '')
  }

  useEffect(() => {
    loadManifest(false)
      .catch((requestError) => setError(requestError.message))
      .finally(() => setLoading(false))
  }, [])

  useEffect(() => {
    if (!activeExperiment || !activeRun) return
    setLoading(true)
    setError('')
    fetch(`/api/experiments/${encodeURIComponent(activeExperiment)}/runs/${encodeURIComponent(activeRun)}`)
      .then(async (response) => {
        const payload = await response.json()
        if (!response.ok) throw new Error(payload.error || 'Could not load the run.')
        return payload
      })
      .then(setRun)
      .catch((requestError) => setError(requestError.message))
      .finally(() => setLoading(false))
  }, [activeExperiment, activeRun])

  const experiment = manifest?.experiments.find((item) => item.name === activeExperiment)
  const visibleEvents = useMemo(() => {
    const normalized = query.trim().toLowerCase()
    return (run?.timeline || []).filter(
      (event) => filters.has(event.type) && (!normalized || eventText(event).toLowerCase().includes(normalized)),
    )
  }, [run, filters, query])
  const firstTimestamp = useMemo(() => {
    const values = (run?.timeline || [])
      .map((event) => new Date(event.timestamp_utc).getTime())
      .filter(Number.isFinite)
    return values.length ? Math.min(...values) : null
  }, [run])

  function chooseExperiment(name) {
    const selected = manifest.experiments.find((item) => item.name === name)
    setActiveExperiment(name)
    setActiveRun(selected?.runs[0]?.run_id || '')
  }

  function toggleFilter(type) {
    setContextView('')
    setFilters((current) => {
      const next = new Set(current)
      if (next.has(type)) next.delete(type)
      else next.add(type)
      return next
    })
  }

  async function refresh() {
    setLoading(true)
    try {
      await loadManifest(true)
      if (activeExperiment && activeRun) {
        const response = await fetch(
          `/api/experiments/${encodeURIComponent(activeExperiment)}/runs/${encodeURIComponent(activeRun)}`,
        )
        setRun(await response.json())
      }
    } catch (requestError) {
      setError(requestError.message)
    } finally {
      setLoading(false)
    }
  }

  return (
    <div className="app-shell">
      <header className="topbar">
        <div className="brand-mark">CR</div>
        <div className="brand-copy">
          <strong>Run Observer</strong>
          <span>agent experiment timeline</span>
        </div>
        <div className="topbar-counts">
          <span>{manifest?.experiment_count ?? '—'} experiments</span>
          <span>{manifest?.run_count ?? '—'} runs</span>
        </div>
        <button className="refresh-button" onClick={refresh} disabled={loading}>
          {loading ? 'Loading…' : 'Reload data'}
        </button>
      </header>

      <aside className="experiments-panel">
        <p className="panel-kicker">Experiments</p>
        <nav aria-label="Experiments">
          {(manifest?.experiments || []).map((item) => (
            <button
              key={item.name}
              className={item.name === activeExperiment ? 'selected' : ''}
              onClick={() => chooseExperiment(item.name)}
            >
              <span>{item.name}</span>
              <em>{item.run_count}</em>
            </button>
          ))}
        </nav>
      </aside>

      <aside className="runs-panel">
        <p className="panel-kicker">Runs</p>
        <nav aria-label="Runs">
          {(experiment?.runs || []).map((item) => (
            <button
              key={item.run_id}
              className={item.run_id === activeRun ? 'selected' : ''}
              onClick={() => setActiveRun(item.run_id)}
            >
              <span>{item.run_id}</span>
              <small>{Object.values(item.event_counts || {}).reduce((sum, value) => sum + value, 0)} events</small>
            </button>
          ))}
        </nav>
      </aside>

      <main className="main-panel">
        {error ? <EmptyState>{error}</EmptyState> : null}
        {!error && !run && !loading ? <EmptyState>No aggregated runs found.</EmptyState> : null}
        {run ? (
          <>
            <section className="run-hero">
              <div>
                <p className="eyebrow">{run.experiment}</p>
                <h1>{run.run_id}</h1>
                <p className="condition">{run.run_summary?.condition || 'No condition label'}</p>
              </div>
              <div className="metric-grid">
                <div><span>Tokens</span><strong>{number(run.run_summary?.total_tokens)}</strong></div>
                <div><span>Requests</span><strong>{number(run.run_summary?.model_requests)}</strong></div>
                <div><span>Actions</span><strong>{number(run.event_counts?.model_does)}</strong></div>
                <div><span>Runtime</span><strong>{duration(run.run_summary?.runtime_seconds)}</strong></div>
              </div>
            </section>

            <section className="toolbar">
              <div className="filter-group" aria-label="Timeline filters">
                {FILTERS.map((item) => (
                  <button
                    key={item.type}
                    className={`${item.type} ${filters.has(item.type) ? 'active' : ''}`}
                    onClick={() => toggleFilter(item.type)}
                  >
                    <span>{item.short}</span>
                    {item.label} · {run.event_counts?.[item.type] ?? 0}
                  </button>
                ))}
                <span className="filter-divider" aria-hidden="true" />
                {CONTEXT_TABS.map((item) => (
                  <button
                    key={item.type}
                    className={`context-tab ${contextView === item.type ? 'active' : ''}`}
                    onClick={() => setContextView((current) => (current === item.type ? '' : item.type))}
                  >
                    <span>{item.short}</span>
                    {item.label}
                  </button>
                ))}
              </div>
              {contextView ? (
                <button className="close-document" onClick={() => setContextView('')}>Back to timeline</button>
              ) : (
                <label className="search-box">
                  <span>Search</span>
                  <input value={query} onChange={(event) => setQuery(event.target.value)} placeholder="command, file, thought…" />
                </label>
              )}
            </section>

            {run.warnings?.length ? (
              <div className="warning-banner">Aggregator warnings: {run.warnings.join(' · ')}</div>
            ) : null}

            {contextView ? (
              <DocumentViewer
                key={`${run.run_id}-${contextView}`}
                type={contextView}
                context={run.context}
                runId={run.run_id}
              />
            ) : (
              <section className="timeline" aria-label="Run timeline">
                {visibleEvents.map((event) => (
                  <TimelineEvent key={event.sequence} event={event} start={firstTimestamp} />
                ))}
                {!visibleEvents.length ? <EmptyState>No events match these filters.</EmptyState> : null}
              </section>
            )}
          </>
        ) : null}
      </main>
    </div>
  )
}

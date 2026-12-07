/** Instant placeholder shown while a page's data loads, so a tap never looks like nothing happened. */
export default function PageLoading() {
  return (
    <div role="status" aria-live="polite" aria-busy="true" className="animate-pulse space-y-4">
      <span className="sr-only">Loading…</span>
      <div className="h-7 w-48 rounded bg-grey-200" />
      <div className="h-4 w-72 max-w-full rounded bg-grey-200" />
      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
        {[0, 1, 2].map((i) => <div key={i} className="h-24 rounded-lg bg-white shadow-sm ring-1 ring-grey-200" />)}
      </div>
      <div className="h-56 rounded-lg bg-white shadow-sm ring-1 ring-grey-200" />
    </div>
  );
}

import { kb, stamp, type DocRow } from "@/lib/expenses";

/** Every version of the supporting document. Opening and downloading go through a permission check and are recorded in the audit trail. */
export function DocList({ expenseId, docs, verifiedVersion }: { expenseId: string; docs: DocRow[]; verifiedVersion?: number | null }) {
  if (!docs.length) return <p className="text-sm text-grey-500">No document uploaded yet.</p>;
  return (
    <ul className="divide-y divide-grey-200 text-sm">
      {docs.map((d, i) => (
        <li key={d.id} className="flex flex-wrap items-start justify-between gap-2 py-2.5">
          <div className="min-w-0">
            <p className="font-semibold text-navy">Version {d.version}{i === 0 ? " (current)" : ""}{verifiedVersion === d.version ? " · verified" : ""}</p>
            <p className="break-words text-charcoal">{d.file_name} · {kb(d.size_bytes)} · {stamp(d.uploaded_at)}</p>
            {d.note && <p className="text-xs text-grey-500">Reason for this version: {d.note}</p>}
            <p className="break-all text-[11px] text-grey-500">SHA-256 {d.sha256}</p>
          </div>
          <div className="flex gap-3 text-sm font-medium">
            <a href={`/admin/expenses/${expenseId}/doc/${d.id}`} target="_blank" rel="noopener noreferrer" className="text-teal-dark underline underline-offset-2">Preview</a>
            <a href={`/admin/expenses/${expenseId}/doc/${d.id}?dl=1`} className="text-teal-dark underline underline-offset-2">Download</a>
          </div>
        </li>
      ))}
    </ul>
  );
}

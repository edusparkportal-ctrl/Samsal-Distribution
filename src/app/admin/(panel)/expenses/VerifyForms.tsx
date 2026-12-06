import { verifyExpense } from "./actions";

/** Verify / request a correction / reject. A reason is mandatory for the last two. Needs a fresh authenticator code. */
export function VerifyForms({ id, back }: { id: string; back: "queue" | "detail" }) {
  const hidden = (<><input type="hidden" name="id" value={id} /><input type="hidden" name="back" value={back} /></>);
  return (
    <div className="grid gap-3 md:grid-cols-3">
      <form action={verifyExpense} className="space-y-2 rounded-md border border-green-200 bg-green-50/50 p-3">
        {hidden}<input type="hidden" name="action" value="verify" />
        <p className="text-sm font-semibold text-green-900">Verify</p>
        <p className="text-xs text-charcoal">The PDF is clear, signed and stamped and matches the transaction.</p>
        <input name="reason" maxLength={500} placeholder="Note (optional)" aria-label="Verification note" className="field-input" />
        <button className="btn-primary px-3 py-1.5 text-sm">Verify document</button>
      </form>
      <form action={verifyExpense} className="space-y-2 rounded-md border border-amber/60 bg-amber/10 p-3">
        {hidden}<input type="hidden" name="action" value="correct" />
        <p className="text-sm font-semibold text-navy">Request a correction</p>
        <textarea name="reason" required minLength={10} maxLength={1000} rows={2} placeholder="What must be fixed? (required)" aria-label="Correction needed" className="field-input" />
        <button className="btn-outline px-3 py-1.5 text-sm">Send back for correction</button>
      </form>
      <form action={verifyExpense} className="space-y-2 rounded-md border border-red-200 bg-red-50/60 p-3">
        {hidden}<input type="hidden" name="action" value="reject" />
        <p className="text-sm font-semibold text-red-800">Reject</p>
        <textarea name="reason" required minLength={10} maxLength={1000} rows={2} placeholder="Why is it rejected? (required)" aria-label="Rejection reason" className="field-input" />
        <button className="rounded-md border border-red-300 bg-white px-3 py-1.5 text-sm font-medium text-red-700 hover:bg-red-50">Reject document</button>
      </form>
    </div>
  );
}

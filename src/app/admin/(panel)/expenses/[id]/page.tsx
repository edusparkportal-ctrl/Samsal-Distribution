import { notFound } from "next/navigation";
import Link from "next/link";
import { Flash } from "@/components/admin/Flash";
import { ExpenseDocUploader } from "@/components/admin/ExpenseDocUploader";
import { Notice, PageHeader, Panel } from "@/components/admin/ui";
import { requireStaff } from "@/lib/auth/session";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { day, money } from "@/lib/finance/format";
import { todayInNairobi } from "@/lib/validation";
import { EVENT_LABEL, EXPENSE_COLS, KIND_LABEL, METHOD_LABEL, stamp, type DocRow, type Expense } from "@/lib/expenses";
import { cancelExpense, recordExpensePayment, requestExpensePayment, submitExpense, updateExpense } from "../actions";
import { DocList } from "../DocList";
import { ExpenseForm } from "../ExpenseForm";
import { StatusBadges } from "../StatusBadges";
import { VerifyForms } from "../VerifyForms";
import { loadLookups, nameMaps } from "../data";

export const dynamic = "force-dynamic";
export const metadata = { title: "Expense" };

type Ev = { id: number; action: string; detail: Record<string, unknown> | null; actor_email: string | null; at: string };
type Req = { id: string; subject: string; status: string; steps: { step_no: number; label: string }[]; current_step: number; created_at: string };

export default async function ExpensePage({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ ok?: string; error?: string }> }) {
  const { id } = await params;
  const sp = await searchParams;
  const ctx = await requireStaff();
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const sb = await createSupabaseServerClient();
  const { data: row } = await sb.from("exp_expenses").select(EXPENSE_COLS).eq("id", id).maybeSingle();
  if (!row) notFound();
  const e = row as Expense;
  const [{ data: docs }, { data: events }, { data: reqs }, maps, { data: emp }, { data: creator }] = await Promise.all([
    sb.from("exp_documents").select("id, version, file_name, size_bytes, sha256, note, uploaded_at, uploaded_by").eq("expense_id", id).order("version", { ascending: false }),
    sb.from("exp_events").select("id, action, detail, actor_email, at").eq("expense_id", id).order("at", { ascending: false }).limit(200),
    sb.from("approval_requests").select("id, subject, status, steps, current_step, created_at").in("subject", ["exp_txn", "exp_payment"]).eq("record_id", id).order("created_at", { ascending: false }),
    nameMaps(),
    e.employee_id ? sb.from("employees").select("full_name").eq("id", e.employee_id).maybeSingle() : Promise.resolve({ data: null }),
    e.created_by ? sb.from("profiles").select("email").eq("id", e.created_by).maybeSingle() : Promise.resolve({ data: null }),
  ]);
  const documents = (docs ?? []) as DocRow[];
  const me = ctx.userId, mine = e.created_by === me;
  const can = (p: Parameters<typeof ctx.has>[0]) => ctx.isSuper || ctx.has(p);
  const draft = e.approval_status === "draft";
  const lookups = draft && can("expenses.record") && (mine || can("expenses.settings")) ? await loadLookups() : null;
  const waiting = ((reqs ?? []) as Req[]).filter((r) => r.status === "pending").map((r) => `${r.subject === "exp_txn" ? "Approval" : "Payment approval"}: ${r.steps?.find((s) => s.step_no === r.current_step)?.label ?? ""}`);
  const payeeName = e.kind === "reimbursement" ? (emp as { full_name: string } | null)?.full_name ?? "Employee" : e.supplier_name ?? "";
  const canVerify = can("expenses.verify") && e.doc_status === "pending_review" && e.approval_status === "submitted" && !mine;
  const canRequestPay = can("expenses.pay") && e.approval_status === "approved" && e.doc_status === "verified" && ["unpaid", "rejected"].includes(e.payment_status);
  const canRecord = can("expenses.pay") && e.payment_status === "approved" && !mine;
  const canCancel = (mine || can("expenses.settings")) && !["cancelled"].includes(e.approval_status) && e.payment_status !== "paid";

  return (
    <>
      <PageHeader title={`${e.number}: ${money(e.amount)}`} description={`${maps.cat.get(e.category_id) ?? ""} · ${maps.dept.get(e.department_id) ?? ""} · ${KIND_LABEL[e.kind] ?? e.kind}`}
        actions={<Link href="/admin/expenses/register" className="btn-outline px-3 py-1.5 text-sm">Back to register</Link>} />
      <Flash ok={sp.ok} error={sp.error} />
      <div className="mb-5"><StatusBadges approval={e.approval_status} doc={e.doc_status} payment={e.payment_status} />{waiting.length > 0 && <p className="mt-2 text-xs text-grey-500">Waiting for → {waiting.join(" · ")}</p>}</div>

      {e.doc_note && ["rejected", "correction_requested"].includes(e.doc_status) && (
        <div className="mb-5"><Notice tone="warn"><strong>{e.doc_status === "rejected" ? "Document rejected" : "Correction requested"}:</strong> {e.doc_note}. Upload a corrected PDF below and submit again.</Notice></div>
      )}

      <div className="space-y-5">
        <Panel title="Details">
          <dl className="grid gap-x-6 gap-y-2 text-sm sm:grid-cols-2">
            {([["Date", day(e.expense_date)], ["Amount", money(e.amount)], ["Paid to", payeeName || "-"], ["Payment method", METHOD_LABEL[e.payment_method] ?? e.payment_method], ["Reference", e.reference ?? "-"],
              ["Payment due", e.due_date ? day(e.due_date) : "-"], ["Recorded by", (creator as { email: string } | null)?.email ?? "-"], ["Submitted", stamp(e.submitted_at) || "-"],
              ["Paid on", e.paid_on ? `${day(e.paid_on)}${e.payment_reference ? ` · ${e.payment_reference}` : ""}` : "-"]] as [string, string][]).map(([k, v]) => (
              <div key={k}><dt className="text-xs font-semibold uppercase tracking-wide text-grey-500">{k}</dt><dd className="break-words text-charcoal">{v}</dd></div>
            ))}
            <div className="sm:col-span-2"><dt className="text-xs font-semibold uppercase tracking-wide text-grey-500">Description</dt><dd className="whitespace-pre-wrap break-words text-charcoal">{e.description}</dd></div>
          </dl>
        </Panel>

        <Panel title="Supporting document (signed and stamped PDF)">
          <DocList expenseId={id} docs={documents} verifiedVersion={e.doc_status === "verified" ? e.verified_version : null} />
          {draft && can("expenses.record") && (mine || can("expenses.settings")) && (
            <div className="mt-5 border-t border-grey-200 pt-4"><ExpenseDocUploader expenseId={id} nextVersion={(documents[0]?.version ?? 0) + 1} /></div>
          )}
          {!draft && e.doc_status !== "verified" && <p className="mt-3 text-xs text-grey-500">The document cannot be replaced after submission. If it needs fixing, the verifier will request a correction and this expense returns to draft.</p>}
        </Panel>

        {canVerify && <Panel title="Verify the document"><VerifyForms id={id} back="detail" /></Panel>}

        {draft && can("expenses.record") && (
          <Panel title="Submit">
            {e.doc_status === "uploaded" ? (
              <form action={submitExpense} className="flex flex-wrap items-center gap-3"><input type="hidden" name="id" value={id} /><button className="btn-primary px-4 py-2 text-sm">Submit for verification and approval</button>
                <span className="text-xs text-grey-500">After submitting, the details can no longer be changed.</span></form>
            ) : <p className="text-sm text-grey-500">Upload the signed and stamped PDF to enable submission.</p>}
          </Panel>
        )}

        {(canRequestPay || canRecord) && (
          <Panel title="Payment">
            {canRequestPay && <form action={requestExpensePayment}><input type="hidden" name="id" value={id} /><button className="btn-primary px-4 py-2 text-sm">Request payment approval</button><span className="ml-3 text-xs text-grey-500">Approved and verified. A payment approver must approve before the payment is recorded.</span></form>}
            {canRecord && (
              <form action={recordExpensePayment} className="grid gap-3 sm:grid-cols-[1fr_10rem_auto]"><input type="hidden" name="id" value={id} />
                <input name="reference" required minLength={3} maxLength={120} placeholder="Payment reference (bank or M-Pesa code)" aria-label="Payment reference" className="field-input" />
                <input type="date" name="paid_on" defaultValue={todayInNairobi()} aria-label="Date paid" className="field-input" />
                <button className="btn-primary px-4 py-2 text-sm">Record payment made</button>
                <p className="text-xs text-grey-500 sm:col-span-3">The payment itself is made outside this system. Recording it posts the amount to the Finance ledger. You need a fresh authenticator code.</p></form>
            )}
          </Panel>
        )}

        {lookups && <Panel title="Edit draft"><ExpenseForm action={updateExpense} lookups={lookups} values={e} submitLabel="Save changes" today={todayInNairobi()} /></Panel>}

        {canCancel && (
          <Panel title="Cancel this expense">
            <form action={cancelExpense} className="flex flex-wrap gap-2"><input type="hidden" name="id" value={id} />
              <input name="reason" required minLength={5} maxLength={300} placeholder="Reason" aria-label="Reason for cancelling" className="field-input max-w-md flex-1" />
              <button className="rounded-md border border-red-300 px-3 py-1.5 text-sm font-medium text-red-700 hover:bg-red-50">Cancel expense</button></form>
            <p className="mt-2 text-xs text-grey-500">Expenses are never deleted; a cancelled one stays in the register and the audit trail.</p>
          </Panel>
        )}

        <Panel title="History">
          {((events ?? []) as Ev[]).length === 0 ? <p className="text-sm text-grey-500">No history visible.</p> : (
            <ol className="space-y-2 text-sm">
              {((events ?? []) as Ev[]).map((v) => {
                const why = (v.detail?.reason ?? v.detail?.note ?? null) as string | null;
                return <li key={v.id} className="border-l-2 border-teal/40 pl-3"><p className="font-medium text-navy">{EVENT_LABEL[v.action] ?? v.action}{v.detail?.version ? ` (version ${String(v.detail.version)})` : ""}</p>
                  <p className="text-xs text-grey-500">{stamp(v.at)}{v.actor_email ? ` · ${v.actor_email}` : ""}</p>{why && <p className="text-charcoal">{why}</p>}</li>;
              })}
            </ol>
          )}
        </Panel>
      </div>
    </>
  );
}

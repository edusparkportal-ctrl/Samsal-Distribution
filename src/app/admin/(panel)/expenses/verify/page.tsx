import Link from "next/link";
import { Flash } from "@/components/admin/Flash";
import { Notice, PageHeader, Panel, StatCard } from "@/components/admin/ui";
import { requirePermission } from "@/lib/auth/session";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { day, money } from "@/lib/finance/format";
import { EXPENSE_COLS, KIND_LABEL, METHOD_LABEL, stamp, type DocRow, type Expense } from "@/lib/expenses";
import { DocList } from "../DocList";
import { VerifyForms } from "../VerifyForms";
import { nameMaps } from "../data";

export const metadata = { title: "Document verification" };
export const dynamic = "force-dynamic";

/** The Super Admin verification dashboard: every submitted expense whose signed PDF is waiting for review. */
export default async function VerifyQueue({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string }> }) {
  const sp = await searchParams;
  const ctx = await requirePermission("expenses.verify", "expenses");
  const sb = await createSupabaseServerClient();
  const [{ data }, maps, { count: verified }, { count: sentBack }] = await Promise.all([
    sb.from("exp_expenses").select(EXPENSE_COLS).eq("doc_status", "pending_review").eq("approval_status", "submitted").order("submitted_at").limit(100),
    nameMaps(),
    sb.from("exp_expenses").select("id", { count: "exact", head: true }).eq("doc_status", "verified"),
    sb.from("exp_expenses").select("id", { count: "exact", head: true }).in("doc_status", ["rejected", "correction_requested"]),
  ]);
  const queue = (data ?? []) as Expense[];
  const ids = queue.map((x) => x.id);
  const { data: docRows } = ids.length ? await sb.from("exp_documents").select("id, expense_id, version, file_name, size_bytes, sha256, note, uploaded_at, uploaded_by").in("expense_id", ids).order("version", { ascending: false }) : { data: [] };
  const byExpense = new Map<string, DocRow[]>();
  for (const d of (docRows ?? []) as (DocRow & { expense_id: string })[]) byExpense.set(d.expense_id, [...(byExpense.get(d.expense_id) ?? []), d]);
  return (
    <>
      <PageHeader title="Document verification" description="Review each signed and stamped PDF against its transaction. Verify it, send it back for correction, or reject it. A reason is mandatory for the last two and is shown to the person who recorded the expense. You cannot verify an expense you recorded." />
      <Flash ok={sp.ok} error={sp.error} />
      <div className="mb-6 grid grid-cols-3 gap-4">
        <StatCard label="Waiting for review" value={queue.length} />
        <StatCard label="Verified so far" value={verified ?? 0} />
        <StatCard label="Sent back or rejected" value={sentBack ?? 0} />
      </div>
      <div className="mb-5"><Notice tone="info">Verifying needs a fresh authenticator code. Documents open in a new tab through a link that expires in 60 seconds, and every opening is recorded.</Notice></div>
      {queue.length === 0 ? <Panel><p className="text-sm text-grey-500">Nothing is waiting for verification.</p></Panel> : (
        <div className="space-y-5">
          {queue.map((e) => {
            const own = e.created_by === ctx.userId;
            return (
              <Panel key={e.id}>
                <div className="mb-3 flex flex-wrap items-start justify-between gap-2">
                  <div>
                    <Link href={`/admin/expenses/${e.id}`} className="text-base font-bold text-navy underline-offset-2 hover:underline">{e.number}</Link>
                    <p className="text-sm text-charcoal">{maps.cat.get(e.category_id)} · {maps.dept.get(e.department_id)} · {KIND_LABEL[e.kind]}</p>
                    <p className="text-sm text-charcoal">{e.supplier_name ?? "Employee reimbursement"} · {METHOD_LABEL[e.payment_method]}{e.reference ? ` · ref ${e.reference}` : ""}</p>
                    <p className="break-words text-sm text-charcoal">{e.description}</p>
                    <p className="text-xs text-grey-500">Expense date {day(e.expense_date)} · submitted {stamp(e.submitted_at)}</p>
                  </div>
                  <strong className="text-xl text-navy">{money(e.amount)}</strong>
                </div>
                <div className="mb-4 rounded-md border border-grey-200 p-3"><DocList expenseId={e.id} docs={byExpense.get(e.id) ?? []} /></div>
                {own ? <Notice tone="warn">You recorded this expense, so someone else must verify it.</Notice> : <VerifyForms id={e.id} back="queue" />}
              </Panel>
            );
          })}
        </div>
      )}
    </>
  );
}

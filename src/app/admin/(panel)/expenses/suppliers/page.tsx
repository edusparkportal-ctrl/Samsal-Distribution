import Link from "next/link";
import { Flash } from "@/components/admin/Flash";
import { PageHeader, Panel, StatCard } from "@/components/admin/ui";
import { requirePermission } from "@/lib/auth/session";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { day, money } from "@/lib/finance/format";
import { EXPENSE_COLS, type Expense } from "@/lib/expenses";
import { todayInNairobi } from "@/lib/validation";

export const metadata = { title: "Supplier payments" };
export const dynamic = "force-dynamic";

type Row = { party_key: string; supplier_id: string | null; supplier_name: string | null; expenses: number; total: number; paid: number; unpaid: number; overdue: number };

export default async function SupplierPayments({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string }> }) {
  const sp = await searchParams;
  await requirePermission("expenses.view", "expenses");
  const sb = await createSupabaseServerClient();
  const [{ data }, { data: open }] = await Promise.all([
    sb.from("exp_supplier_summary").select("party_key, supplier_id, supplier_name, expenses, total, paid, unpaid, overdue").order("unpaid", { ascending: false }).limit(300),
    sb.from("exp_expenses").select(EXPENSE_COLS).eq("approval_status", "approved").neq("kind", "reimbursement").not("payment_status", "in", "(paid,cancelled)").order("due_date", { ascending: true, nullsFirst: false }).limit(100),
  ]);
  const rows = (data ?? []) as Row[];
  const sum = (k: "total" | "paid" | "unpaid" | "overdue") => rows.reduce((s, r) => s + Number(r[k]), 0);
  const today = todayInNairobi();
  return (
    <>
      <PageHeader title="Supplier payments" description="What has been approved for each supplier or payee, what has been paid and what is still owed. Only approved expenses count." />
      <Flash ok={sp.ok} error={sp.error} />
      <div className="mb-6 grid grid-cols-2 gap-4 lg:grid-cols-4">
        <StatCard label="Approved in total" value={money(sum("total"))} /><StatCard label="Paid" value={money(sum("paid"))} />
        <StatCard label="Still owed" value={money(sum("unpaid"))} /><StatCard label="Overdue" value={money(sum("overdue"))} />
      </div>
      <div className="space-y-5">
        <Panel title="By supplier / payee">
          {rows.length === 0 ? <p className="text-sm text-grey-500">No approved supplier expenses yet.</p> : (
            <div className="overflow-x-auto"><table className="w-full text-left text-sm"><thead><tr className="border-b border-grey-200 text-xs uppercase tracking-wide text-grey-500"><th className="py-2 pr-3">Payee</th><th className="pr-3 text-right">Expenses</th><th className="pr-3 text-right">Total</th><th className="pr-3 text-right">Paid</th><th className="pr-3 text-right">Owed</th><th className="text-right">Overdue</th></tr></thead>
              <tbody>{rows.map((r) => <tr key={r.party_key} className="border-b border-grey-100"><td className="py-2 pr-3 font-medium text-navy">{r.supplier_name}</td><td className="pr-3 text-right">{r.expenses}</td><td className="pr-3 text-right">{money(r.total)}</td><td className="pr-3 text-right">{money(r.paid)}</td><td className="pr-3 text-right font-medium">{money(r.unpaid)}</td><td className={`text-right ${Number(r.overdue) > 0 ? "font-semibold text-red-700" : ""}`}>{money(r.overdue)}</td></tr>)}</tbody></table></div>
          )}
        </Panel>
        <Panel title="Approved and still to be paid">
          {((open ?? []) as Expense[]).length === 0 ? <p className="text-sm text-grey-500">Nothing is waiting to be paid.</p> : (
            <ul className="divide-y divide-grey-200 text-sm">{((open ?? []) as Expense[]).map((r) => (
              <li key={r.id} className="flex flex-wrap justify-between gap-2 py-2.5"><div><Link href={`/admin/expenses/${r.id}`} className="font-semibold text-navy hover:underline">{r.number}</Link><span className="text-charcoal"> · {r.supplier_name}</span>
                <p className="text-xs text-grey-500">{r.due_date ? `Due ${day(r.due_date)}${r.due_date < today ? " · OVERDUE" : ""}` : "No due date"} · {r.payment_status.replace(/_/g, " ")}</p></div><strong>{money(r.amount)}</strong></li>))}</ul>
          )}
        </Panel>
      </div>
    </>
  );
}

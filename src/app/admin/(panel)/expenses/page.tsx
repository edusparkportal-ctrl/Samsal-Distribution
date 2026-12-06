import Link from "next/link";
import { Flash } from "@/components/admin/Flash";
import { Badge, PageHeader, Panel, StatCard } from "@/components/admin/ui";
import { requirePermission } from "@/lib/auth/session";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { day, isDate, money } from "@/lib/finance/format";
import { EXPENSE_COLS, KIND_LABEL, type Expense } from "@/lib/expenses";
import { todayInNairobi } from "@/lib/validation";
import { StatusBadges } from "./StatusBadges";
import { nameMaps } from "./data";

export const metadata = { title: "Expenses" };
export const dynamic = "force-dynamic";

type Overview = {
  total_spend: number; total_count: number; pending_count: number; pending_amount: number; verify_count: number; draft_count: number; unpaid_count: number; unpaid_amount: number;
  overdue_count: number; paid_count: number; paid_amount: number; payment_pending: number;
  departments: { department: string; spent: number | null; pending: number | null; budget: number }[]; categories: { category: string; spent: number }[];
  months: { month: string; spent: number }[]; petty: { fund: string; balance: number; low: number }[];
};
type BudgetRow = { budget_id: string; name: string; department_id: string | null; category_id: string | null; period_start: string; period_end: string; budget: number; warn_percent: number; enforcement: string; spent: number; pending: number };

function Bar({ value, max, tone = "bg-teal" }: { value: number; max: number; tone?: string }) {
  return <div className="h-2 w-full rounded-full bg-grey-200"><div className={`h-2 rounded-full ${tone}`} style={{ width: `${Math.min(100, max > 0 ? (value / max) * 100 : 0)}%` }} /></div>;
}

export default async function ExpensesDashboard({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; from?: string; to?: string }> }) {
  const sp = await searchParams;
  await requirePermission("expenses.view", "expenses");
  const today = todayInNairobi();
  const from = sp.from && isDate(sp.from) ? sp.from : `${today.slice(0, 7)}-01`;
  const to = sp.to && isDate(sp.to) ? sp.to : today;
  const sb = await createSupabaseServerClient();
  const [{ data: ov, error }, { data: budgets }, { data: recent }, maps] = await Promise.all([
    sb.rpc("exp_overview", { p_from: from, p_to: to < from ? from : to }),
    sb.from("exp_budget_status").select("budget_id, name, department_id, category_id, period_start, period_end, budget, warn_percent, enforcement, spent, pending").eq("is_active", true).lte("period_start", today).gte("period_end", today).order("name"),
    sb.from("exp_expenses").select(EXPENSE_COLS).order("created_at", { ascending: false }).limit(8),
    nameMaps(),
  ]);
  const d = (ov ?? {}) as Partial<Overview>;
  const maxMonth = Math.max(1, ...(d.months ?? []).map((m) => Number(m.spent)));
  const maxCat = Math.max(1, ...(d.categories ?? []).map((c) => Number(c.spent)));
  return (
    <>
      <PageHeader title="Expenses" description="Spending, approvals, unpaid and paid expenses and budgets. Spending counts approved expenses by expense date."
        actions={<><Link href="/admin/expenses/new" className="btn-primary px-3 py-1.5 text-sm">Record an expense</Link><Link href="/admin/expenses/register" className="btn-outline px-3 py-1.5 text-sm">Register</Link></>} />
      <Flash ok={sp.ok} error={sp.error ?? (error ? "The dashboard could not be loaded." : undefined)} />
      <form className="mb-5 flex flex-wrap items-end gap-2 text-sm" action="/admin/expenses">
        <label><span className="field-label">From</span><input type="date" name="from" defaultValue={from} className="field-input" /></label>
        <label><span className="field-label">To</span><input type="date" name="to" defaultValue={to} className="field-input" /></label>
        <button className="btn-outline px-3 py-2 text-sm">Show</button>
      </form>

      <div className="mb-6 grid grid-cols-2 gap-4 lg:grid-cols-5">
        <StatCard label="Total spending" value={money(d.total_spend ?? 0)} hint={`${d.total_count ?? 0} approved expense(s)`} href="/admin/expenses/register" />
        <StatCard label="Pending approvals" value={d.pending_count ?? 0} hint={money(d.pending_amount ?? 0)} href="/admin/expenses/register?status=submitted" />
        <StatCard label="Awaiting verification" value={d.verify_count ?? 0} hint={`${d.draft_count ?? 0} draft(s) in progress`} href="/admin/expenses/register?status=pending_review" />
        <StatCard label="Unpaid expenses" value={money(d.unpaid_amount ?? 0)} hint={`${d.unpaid_count ?? 0} approved${(d.overdue_count ?? 0) > 0 ? ` · ${d.overdue_count} overdue` : ""}`} href="/admin/expenses/register?status=unpaid" />
        <StatCard label="Paid expenses" value={money(d.paid_amount ?? 0)} hint={`${d.paid_count ?? 0} paid`} href="/admin/expenses/register?status=paid" />
      </div>

      <div className="grid gap-5 lg:grid-cols-2">
        <Panel title="Departmental spending against budget">
          {(d.departments ?? []).length === 0 ? <p className="text-sm text-grey-500">No spending in this period.</p> : (
            <ul className="space-y-3 text-sm">
              {(d.departments ?? []).map((x) => {
                const spent = Number(x.spent ?? 0), pend = Number(x.pending ?? 0), b = Number(x.budget ?? 0), pct = b > 0 ? Math.round((spent / b) * 100) : null;
                return <li key={x.department}><div className="flex justify-between gap-2"><span className="font-medium text-navy">{x.department}</span><span className="text-charcoal">{money(spent)}{b > 0 ? ` of ${money(b)}` : ""}</span></div>
                  <Bar value={spent} max={b > 0 ? b : Math.max(spent, 1)} tone={pct !== null && pct >= 100 ? "bg-red-600" : pct !== null && pct >= 80 ? "bg-amber" : "bg-teal"} />
                  <p className="text-xs text-grey-500">{pct !== null ? `${pct}% of budget` : "No department budget set"}{pend > 0 ? ` · ${money(pend)} pending approval` : ""}</p></li>;
              })}
            </ul>
          )}
        </Panel>
        <Panel title="Spending by category">
          {(d.categories ?? []).length === 0 ? <p className="text-sm text-grey-500">No approved spending in this period.</p> : (
            <ul className="space-y-2.5 text-sm">{(d.categories ?? []).slice(0, 10).map((c) => <li key={c.category}><div className="flex justify-between gap-2"><span className="text-charcoal">{c.category}</span><span className="font-medium text-navy">{money(c.spent)}</span></div><Bar value={Number(c.spent)} max={maxCat} /></li>)}</ul>
          )}
        </Panel>
        <Panel title="Last six months">
          <ul className="space-y-2 text-sm">{(d.months ?? []).map((m) => <li key={m.month} className="grid grid-cols-[4.5rem_1fr_7rem] items-center gap-2"><span className="text-grey-500">{m.month}</span><Bar value={Number(m.spent)} max={maxMonth} tone="bg-navy" /><span className="text-right text-charcoal">{money(m.spent)}</span></li>)}</ul>
        </Panel>
        <Panel title="Budgets in force today">
          {(budgets ?? []).length === 0 ? <p className="text-sm text-grey-500">No active budgets. Set them in Budgets.</p> : (
            <ul className="space-y-3 text-sm">
              {((budgets ?? []) as BudgetRow[]).map((b) => {
                const pct = Number(b.budget) > 0 ? Math.round(((Number(b.spent) + Number(b.pending)) / Number(b.budget)) * 100) : 0;
                return <li key={b.budget_id}><div className="flex flex-wrap justify-between gap-2"><span className="font-medium text-navy">{b.name} {b.enforcement === "block" && <Badge tone="red">Hard limit</Badge>}</span><span className="text-charcoal">{pct}%</span></div>
                  <Bar value={Number(b.spent) + Number(b.pending)} max={Number(b.budget)} tone={pct >= 100 ? "bg-red-600" : pct >= b.warn_percent ? "bg-amber" : "bg-teal"} />
                  <p className="text-xs text-grey-500">{money(Number(b.spent) + Number(b.pending))} of {money(b.budget)} · {maps.dept.get(b.department_id ?? "") ?? "all departments"} · {maps.cat.get(b.category_id ?? "") ?? "all categories"}</p></li>;
              })}
            </ul>
          )}
        </Panel>
        {(d.petty ?? []).length > 0 && (
          <Panel title="Petty cash"><ul className="space-y-2 text-sm">{(d.petty ?? []).map((p) => <li key={p.fund} className="flex justify-between gap-2"><span className="text-charcoal">{p.fund}</span><span className={`font-medium ${Number(p.low) > 0 && Number(p.balance) <= Number(p.low) ? "text-red-700" : "text-navy"}`}>{money(p.balance)}</span></li>)}</ul>
            <Link href="/admin/expenses/petty" className="mt-3 inline-block text-xs font-medium text-teal-dark underline underline-offset-2">Manage petty cash</Link></Panel>
        )}
        <Panel title="Latest expenses" className="lg:col-span-2">
          <ul className="divide-y divide-grey-200 text-sm">
            {((recent ?? []) as Expense[]).map((r) => (
              <li key={r.id} className="flex flex-wrap items-start justify-between gap-2 py-2.5">
                <div className="min-w-0"><Link href={`/admin/expenses/${r.id}`} className="font-semibold text-navy hover:underline">{r.number}</Link><span className="text-charcoal"> · {maps.cat.get(r.category_id)} · {day(r.expense_date)} · {KIND_LABEL[r.kind]}</span>
                  <div className="mt-1"><StatusBadges approval={r.approval_status} doc={r.doc_status} payment={r.payment_status} /></div></div>
                <strong>{money(r.amount)}</strong>
              </li>
            ))}
          </ul>
        </Panel>
      </div>
    </>
  );
}

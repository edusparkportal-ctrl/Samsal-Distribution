import Link from "next/link";
import { Flash } from "@/components/admin/Flash";
import { PageHeader, Panel } from "@/components/admin/ui";
import { requirePermission } from "@/lib/auth/session";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { day, money } from "@/lib/finance/format";
import { APPROVAL_LABEL, DOC_LABEL, EXPENSE_COLS, KIND_LABEL, PAY_LABEL, type Expense } from "@/lib/expenses";
import { StatusBadges } from "../StatusBadges";
import { nameMaps } from "../data";

export const metadata = { title: "Expense register" };
export const dynamic = "force-dynamic";

type SP = { ok?: string; error?: string; status?: string; kind?: string; department?: string; q?: string };
const FILTERS: { key: string; label: string; col: "approval_status" | "doc_status" | "payment_status"; value: string }[] = [
  { key: "draft", label: "Drafts", col: "approval_status", value: "draft" },
  { key: "submitted", label: "Awaiting approval", col: "approval_status", value: "submitted" },
  { key: "pending_review", label: "Awaiting verification", col: "doc_status", value: "pending_review" },
  { key: "correction_requested", label: "Correction requested", col: "doc_status", value: "correction_requested" },
  { key: "unpaid", label: "Approved, unpaid", col: "payment_status", value: "unpaid" },
  { key: "pending_approval", label: "Payment awaiting approval", col: "payment_status", value: "pending_approval" },
  { key: "paid", label: "Paid", col: "payment_status", value: "paid" },
  { key: "rejected", label: "Rejected", col: "approval_status", value: "rejected" },
];

export default async function Register({ searchParams }: { searchParams: Promise<SP> }) {
  const sp = await searchParams;
  await requirePermission("expenses.record", "expenses");
  const sb = await createSupabaseServerClient();
  const f = FILTERS.find((x) => x.key === sp.status);
  let q = sb.from("exp_expenses").select(EXPENSE_COLS).order("created_at", { ascending: false }).limit(300);
  if (f) q = q.eq(f.col, f.value);
  if (f?.key === "unpaid") q = q.eq("approval_status", "approved");
  if (sp.kind && ["standard", "reimbursement", "petty_cash"].includes(sp.kind)) q = q.eq("kind", sp.kind);
  if (sp.department && /^[0-9a-f-]{36}$/i.test(sp.department)) q = q.eq("department_id", sp.department);
  const term = (sp.q ?? "").trim().replace(/[%,()]/g, " ").slice(0, 60);
  if (term) q = q.or(`number.ilike.%${term}%,description.ilike.%${term}%,supplier_name.ilike.%${term}%,reference.ilike.%${term}%`);
  const [{ data }, maps] = await Promise.all([q, nameMaps()]);
  const rows = (data ?? []) as Expense[];
  const total = rows.reduce((s, r) => s + Number(r.amount), 0);
  const chip = (active: boolean) => `rounded-full border px-3 py-1 text-xs font-medium ${active ? "border-navy bg-navy text-white" : "border-grey-200 bg-white text-charcoal hover:bg-grey-100"}`;
  return (
    <>
      <PageHeader title="Expense register" description="Every expense with its three separate statuses: approval, document verification and payment. People who only record expenses see their own."
        actions={<Link href="/admin/expenses/new" className="btn-primary px-3 py-1.5 text-sm">Record an expense</Link>} />
      <Flash ok={sp.ok} error={sp.error} />
      <div className="mb-4 flex flex-wrap gap-2">
        <Link href="/admin/expenses/register" className={chip(!f)}>All</Link>
        {FILTERS.map((x) => <Link key={x.key} href={`/admin/expenses/register?status=${x.key}`} className={chip(f?.key === x.key)}>{x.label}</Link>)}
      </div>
      <form className="mb-4 flex flex-wrap gap-2 text-sm" action="/admin/expenses/register">
        {f && <input type="hidden" name="status" value={f.key} />}
        <input name="q" defaultValue={sp.q ?? ""} placeholder="Search number, payee, reference, description" aria-label="Search" className="field-input max-w-sm flex-1" />
        <select name="kind" defaultValue={sp.kind ?? ""} aria-label="Type" className="field-input w-auto"><option value="">All types</option>{Object.entries(KIND_LABEL).map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select>
        <select name="department" defaultValue={sp.department ?? ""} aria-label="Department" className="field-input w-auto"><option value="">All departments</option>{[...maps.dept].map(([k, n]) => <option key={k} value={k}>{n}</option>)}</select>
        <button className="btn-outline px-3 py-1.5 text-sm">Filter</button>
      </form>
      <Panel>
        {rows.length === 0 ? <p className="text-sm text-grey-500">No expenses match.</p> : (
          <>
            <ul className="divide-y divide-grey-200 text-sm">
              {rows.map((r) => (
                <li key={r.id} className="flex flex-wrap items-start justify-between gap-3 py-3">
                  <div className="min-w-0">
                    <Link href={`/admin/expenses/${r.id}`} className="font-semibold text-navy underline-offset-2 hover:underline">{r.number}</Link>
                    <span className="text-charcoal"> · {maps.cat.get(r.category_id)} · {maps.dept.get(r.department_id)}</span>
                    <p className="break-words text-charcoal">{r.description}</p>
                    <p className="text-xs text-grey-500">{day(r.expense_date)} · {r.supplier_name ?? KIND_LABEL[r.kind]}{r.reference ? ` · ${r.reference}` : ""}</p>
                    <div className="mt-1"><StatusBadges approval={r.approval_status} doc={r.doc_status} payment={r.payment_status} /></div>
                  </div>
                  <strong className="whitespace-nowrap">{money(r.amount)}</strong>
                </li>
              ))}
            </ul>
            <p className="mt-3 border-t border-grey-200 pt-3 text-sm text-charcoal">{rows.length} expense(s) shown · total {money(total)}{rows.length === 300 ? " (the 300 most recent: narrow the filter for more)" : ""}</p>
          </>
        )}
      </Panel>
      <p className="mt-3 text-xs text-grey-500">Statuses — approval: {Object.values(APPROVAL_LABEL).join(", ")}. Document: {Object.values(DOC_LABEL).join(", ")}. Payment: {Object.values(PAY_LABEL).join(", ")}.</p>
    </>
  );
}

import { Flash } from "@/components/admin/Flash";
import { PageHeader, Panel, StatCard } from "@/components/admin/ui";
import { requirePermission } from "@/lib/auth/session";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { isDate, money } from "@/lib/finance/format";
import { summarise, type ReportRow } from "@/lib/expenses-pdf";
import { todayInNairobi } from "@/lib/validation";
import { nameMaps } from "../data";

export const metadata = { title: "Expense reports" };
export const dynamic = "force-dynamic";

type SP = { ok?: string; error?: string; from?: string; to?: string; department?: string; category?: string; status?: string };
const STATUS_OPTIONS = [["", "Any status"], ["draft", "Draft"], ["submitted", "Awaiting approval"], ["approved", "Approved"], ["rejected", "Rejected"], ["pending_review", "Document awaiting verification"], ["verified", "Document verified"], ["unpaid", "Unpaid"], ["paid", "Paid"]];

export default async function Reports({ searchParams }: { searchParams: Promise<SP> }) {
  const sp = await searchParams;
  await requirePermission("expenses.reports", "expenses");
  const today = todayInNairobi();
  const from = sp.from && isDate(sp.from) ? sp.from : `${today.slice(0, 7)}-01`, to = sp.to && isDate(sp.to) ? sp.to : today;
  const dept = sp.department && /^[0-9a-f-]{36}$/i.test(sp.department) ? sp.department : "", cat = sp.category && /^[0-9a-f-]{36}$/i.test(sp.category) ? sp.category : "";
  const status = STATUS_OPTIONS.some(([v]) => v === (sp.status ?? "")) ? sp.status ?? "" : "";
  const sb = await createSupabaseServerClient();
  const maps = await nameMaps();
  const { data, error } = await sb.rpc("exp_report_rows", { p_from: from, p_to: to < from ? from : to, p_department: dept || null, p_category: cat || null, p_status: status || null });
  const rows = (data ?? []) as ReportRow[];
  const approved = rows.filter((r) => r.approval_status === "approved");
  const spent = approved.reduce((s, r) => s + Number(r.amount), 0), paid = approved.filter((r) => r.payment_status === "paid").reduce((s, r) => s + Number(r.amount), 0);
  const qp = new URLSearchParams({ from, to });
  if (dept) qp.set("department", dept);
  if (cat) qp.set("category", cat);
  if (status) qp.set("status", status);
  const qs = qp.toString();
  const byDept = summarise(rows, (r) => r.department), byCat = summarise(rows, (r) => r.category);
  return (
    <>
      <PageHeader title="Expense reports" description="Choose a period and filters, then download the report as a PDF or as an Excel workbook. Each download needs a fresh authenticator code and is recorded." />
      <Flash ok={sp.ok} error={sp.error ?? (error ? error.message : undefined)} />
      <Panel className="mb-5">
        <form action="/admin/expenses/reports" className="grid gap-3 text-sm sm:grid-cols-2 lg:grid-cols-5">
          <label><span className="field-label">From</span><input type="date" name="from" defaultValue={from} className="field-input" /></label>
          <label><span className="field-label">To</span><input type="date" name="to" defaultValue={to} className="field-input" /></label>
          <label><span className="field-label">Department</span><select name="department" defaultValue={dept} className="field-input"><option value="">All</option>{[...maps.dept].map(([k, n]) => <option key={k} value={k}>{n}</option>)}</select></label>
          <label><span className="field-label">Category</span><select name="category" defaultValue={cat} className="field-input"><option value="">All</option>{[...maps.cat].map(([k, n]) => <option key={k} value={k}>{n}</option>)}</select></label>
          <label><span className="field-label">Status</span><select name="status" defaultValue={status} className="field-input">{STATUS_OPTIONS.map(([v, l]) => <option key={v} value={v}>{l}</option>)}</select></label>
          <div className="flex flex-wrap items-end gap-2 sm:col-span-2 lg:col-span-5"><button className="btn-outline px-4 py-2 text-sm">Preview</button>
            <a href={`/admin/expenses/reports/download?format=pdf&${qs}`} className="btn-primary px-4 py-2 text-sm">Download PDF</a>
            <a href={`/admin/expenses/reports/download?format=xlsx&${qs}`} className="btn-primary px-4 py-2 text-sm">Download Excel</a></div>
        </form>
      </Panel>
      <div className="mb-5 grid grid-cols-2 gap-4 lg:grid-cols-4">
        <StatCard label="Expenses in report" value={rows.length} /><StatCard label="Spending (approved)" value={money(spent)} /><StatCard label="Paid" value={money(paid)} /><StatCard label="Approved, unpaid" value={money(spent - paid)} />
      </div>
      <div className="grid gap-5 lg:grid-cols-2">
        {[["By department", byDept], ["By category", byCat]].map(([title, items]) => (
          <Panel key={title as string} title={title as string}>
            {(items as typeof byDept).length === 0 ? <p className="text-sm text-grey-500">No approved expenses.</p> : (
              <table className="w-full text-sm"><tbody>{(items as typeof byDept).map((i) => <tr key={i.name} className="border-b border-grey-100"><td className="py-1.5 pr-2 text-charcoal">{i.name}</td><td className="text-right text-grey-500">{i.count}</td><td className="pl-3 text-right font-medium text-navy">{money(i.spent)}</td></tr>)}</tbody></table>
            )}
          </Panel>
        ))}
      </div>
    </>
  );
}

import { redirect } from "next/navigation";
import { PageHeader, Panel } from "@/components/admin/ui";
import { requireStaff } from "@/lib/auth/session";
import { todayInNairobi } from "@/lib/validation";

export const metadata = { title: "Data exports" };
export const dynamic = "force-dynamic";

const input = "field-input";

export default async function ExportsPage() {
  const ctx = await requireStaff();
  const tx = ctx.has("finance.export") && ctx.moduleEnabled("finance");
  const emp = ctx.has("people.export") && ctx.moduleEnabled("people");
  const pay = ctx.has("people.payroll_export") && ctx.moduleEnabled("people");
  if (!tx && !emp && !pay) redirect("/admin/forbidden");
  const today = todayInNairobi();
  const monthStart = `${today.slice(0, 7)}-01`;
  return (
    <>
      <PageHeader title="Data exports" description="Download records as CSV files that open in Excel. Each download asks for a fresh authenticator code and is written to the security log." />
      <div className="grid gap-5 lg:grid-cols-2">
        {tx && (
          <Panel title="Transactions" className="scroll-mt-20">
            <div id="transactions" />
            <p className="mb-3 text-sm text-grey-500">Every income and expense recorded in the finance ledger for the period you choose.</p>
            <form action="/admin/exports/download" method="get" className="grid gap-3 sm:grid-cols-2">
              <input type="hidden" name="type" value="transactions" />
              <label className="text-sm"><span className="mb-1 block font-medium text-navy">From</span><input type="date" name="from" defaultValue={monthStart} required className={input} /></label>
              <label className="text-sm"><span className="mb-1 block font-medium text-navy">To</span><input type="date" name="to" defaultValue={today} required className={input} /></label>
              <label className="text-sm sm:col-span-2"><span className="mb-1 block font-medium text-navy">Type</span>
                <select name="kind" className={input}><option value="">Income and expenses</option><option value="income">Income only</option><option value="expense">Expenses only</option></select></label>
              <div className="sm:col-span-2"><button className="btn-primary px-4 py-2 text-sm">Download CSV</button></div>
            </form>
          </Panel>
        )}
        {emp && (
          <Panel title="Employees" className="scroll-mt-20">
            <div id="employees" />
            <p className="mb-3 text-sm text-grey-500">The employee directory: number, name, contact, department, job title, manager, type, status and dates. Salary details are not included.</p>
            <form action="/admin/exports/download" method="get" className="grid gap-3">
              <input type="hidden" name="type" value="employees" />
              <label className="text-sm"><span className="mb-1 block font-medium text-navy">Status</span>
                <select name="status" className={input}><option value="">Everyone</option><option value="active">Active</option><option value="on_notice">On notice</option><option value="left">Left</option></select></label>
              <div><button className="btn-primary px-4 py-2 text-sm">Download CSV</button></div>
            </form>
          </Panel>
        )}
        {pay && (
          <Panel title="Payroll records" className="scroll-mt-20">
            <div id="payroll" />
            <p className="mb-3 text-sm text-grey-500">One row per employee per payroll run (gross pay, deductions, net pay) for runs that overlap the period. Cancelled runs are left out. This is sensitive data.</p>
            <form action="/admin/exports/download" method="get" className="grid gap-3 sm:grid-cols-2">
              <input type="hidden" name="type" value="payroll" />
              <label className="text-sm"><span className="mb-1 block font-medium text-navy">From</span><input type="date" name="from" defaultValue={`${today.slice(0, 4)}-01-01`} required className={input} /></label>
              <label className="text-sm"><span className="mb-1 block font-medium text-navy">To</span><input type="date" name="to" defaultValue={today} required className={input} /></label>
              <div className="sm:col-span-2"><button className="btn-primary px-4 py-2 text-sm">Download CSV</button></div>
            </form>
          </Panel>
        )}
      </div>
    </>
  );
}

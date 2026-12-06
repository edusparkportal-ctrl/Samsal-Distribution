import { METHOD_LABEL, KIND_LABEL, type Expense } from "@/lib/expenses";

type Opt = { id: string; name: string };
export type FormLookups = { cats: Opt[]; depts: Opt[]; suppliers: Opt[]; employees: { id: string; full_name: string }[]; funds: Opt[] };

/** The expense details form, used to record a new expense and to edit a draft. Every rule is enforced again by the database. */
export function ExpenseForm({ action, lookups, values, submitLabel, today }: { action: (fd: FormData) => void | Promise<void>; lookups: FormLookups; values?: Partial<Expense>; submitLabel: string; today: string }) {
  const v = values ?? {};
  return (
    <form action={action} className="grid gap-4 text-sm sm:grid-cols-2">
      {v.id && <input type="hidden" name="id" value={v.id} />}
      <label><span className="field-label">Type</span>
        <select name="kind" defaultValue={v.kind ?? "standard"} className="field-input">{Object.entries(KIND_LABEL).map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select>
        <span className="mt-1 block text-xs text-grey-500">Reimbursements need an employee; petty cash needs a fund.</span></label>
      <label><span className="field-label">Date of expense</span><input type="date" name="expense_date" required defaultValue={v.expense_date ?? today} max={today} className="field-input" /></label>
      <label><span className="field-label">Category</span>
        <select name="category_id" required defaultValue={v.category_id ?? ""} className="field-input"><option value="">Choose…</option>{lookups.cats.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}</select></label>
      <label><span className="field-label">Department</span>
        <select name="department_id" required defaultValue={v.department_id ?? ""} className="field-input"><option value="">Choose…</option>{lookups.depts.map((d) => <option key={d.id} value={d.id}>{d.name}</option>)}</select></label>
      <label><span className="field-label">Amount (KES)</span><input name="amount" required inputMode="decimal" defaultValue={v.amount ?? ""} className="field-input" /></label>
      <label><span className="field-label">Payment method</span>
        <select name="payment_method" defaultValue={v.payment_method ?? "bank_transfer"} className="field-input">{Object.entries(METHOD_LABEL).filter(([k]) => k !== "petty_cash").map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select>
        <span className="mt-1 block text-xs text-grey-500">Ignored for petty cash.</span></label>
      <label><span className="field-label">Supplier</span>
        <select name="supplier_id" defaultValue={v.supplier_id ?? ""} className="field-input"><option value="">Not in the supplier list</option>{lookups.suppliers.map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}</select></label>
      <label><span className="field-label">Or type who is paid</span><input name="supplier_name" maxLength={160} defaultValue={v.supplier_id ? "" : v.supplier_name ?? ""} className="field-input" placeholder="For one-off payees" /></label>
      <label><span className="field-label">Employee to reimburse</span>
        <select name="employee_id" defaultValue={v.employee_id ?? ""} className="field-input"><option value="">Not a reimbursement</option>{lookups.employees.map((e) => <option key={e.id} value={e.id}>{e.full_name}</option>)}</select></label>
      <label><span className="field-label">Petty cash fund</span>
        <select name="petty_fund_id" defaultValue={v.petty_fund_id ?? ""} className="field-input"><option value="">Not petty cash</option>{lookups.funds.map((f) => <option key={f.id} value={f.id}>{f.name}</option>)}</select></label>
      <label><span className="field-label">Invoice or receipt reference</span><input name="reference" maxLength={120} defaultValue={v.reference ?? ""} className="field-input" /></label>
      <label><span className="field-label">Payment due date (optional)</span><input type="date" name="due_date" defaultValue={v.due_date ?? ""} className="field-input" /></label>
      <label className="sm:col-span-2"><span className="field-label">What was it for?</span><textarea name="description" required minLength={3} maxLength={500} rows={3} defaultValue={v.description ?? ""} className="field-input" /></label>
      <div className="sm:col-span-2"><button className="btn-primary px-5 py-2 text-sm">{submitLabel}</button></div>
    </form>
  );
}

import { Flash } from "@/components/admin/Flash";
import { PageHeader, Panel } from "@/components/admin/ui";
import { requirePermission } from "@/lib/auth/session";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { day, money } from "@/lib/finance/format";
import { todayInNairobi } from "@/lib/validation";
import { addPettyFund, pettyCount, pettyTopup } from "../actions";
import { nameMaps } from "../data";

export const metadata = { title: "Petty cash" };
export const dynamic = "force-dynamic";

type Fund = { fund_id: string; name: string; float_amount: number; low_balance_alert: number; is_active: boolean; balance: number };
type Entry = { id: string; fund_id: string; kind: string; amount: number; entry_date: string; note: string | null; expense_id: string | null };
const KIND: Record<string, string> = { topup: "Top-up", expense: "Expense paid", adjustment: "Count adjustment" };

export default async function Petty({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string }> }) {
  const sp = await searchParams;
  await requirePermission("expenses.petty", "expenses");
  const sb = await createSupabaseServerClient();
  const [{ data: funds }, { data: entries }, maps] = await Promise.all([
    sb.from("exp_petty_balances").select("fund_id, name, float_amount, low_balance_alert, is_active, balance").order("name"),
    sb.from("exp_petty_entries").select("id, fund_id, kind, amount, entry_date, note, expense_id").order("created_at", { ascending: false }).limit(300),
    nameMaps(),
  ]);
  const list = (funds ?? []) as Fund[], active = list.filter((f) => f.is_active);
  const today = todayInNairobi();
  return (
    <>
      <PageHeader title="Petty cash" description="Each fund holds cash for small day-to-day costs. Money goes in by top-up and out only when a petty cash expense is approved and paid, so the balance always matches the records. A cash count records any difference as an adjustment with an explanation." />
      <Flash ok={sp.ok} error={sp.error} />
      <div className="space-y-5">
        {list.length === 0 && <Panel><p className="text-sm text-grey-500">No funds yet. Create one below.</p></Panel>}
        {list.map((f) => {
          const low = Number(f.low_balance_alert) > 0 && Number(f.balance) <= Number(f.low_balance_alert);
          const mine = ((entries ?? []) as Entry[]).filter((e) => e.fund_id === f.fund_id).slice(0, 12);
          return (
            <Panel key={f.fund_id} title={`${f.name}${f.is_active ? "" : " (inactive)"}`}>
              <p className="mb-3 text-2xl font-bold text-navy">{money(f.balance)} {low && <span className="ml-2 rounded-full bg-red-100 px-2.5 py-0.5 align-middle text-xs font-semibold text-red-800">Running low</span>}</p>
              <p className="mb-4 text-xs text-grey-500">Float {money(f.float_amount)} · alert at or below {money(f.low_balance_alert)}</p>
              {f.is_active && (
                <div className="mb-4 grid gap-4 lg:grid-cols-2">
                  <form action={pettyTopup} className="grid gap-2 sm:grid-cols-2"><input type="hidden" name="fund_id" value={f.fund_id} />
                    <p className="text-sm font-semibold text-navy sm:col-span-2">Top up</p>
                    <input name="amount" required inputMode="decimal" placeholder="Amount (KES)" aria-label="Top-up amount" className="field-input" />
                    <input type="date" name="entry_date" defaultValue={today} aria-label="Date" className="field-input" />
                    <input name="note" required minLength={3} maxLength={500} placeholder="Source, e.g. bank withdrawal reference" aria-label="Source of the money" className="field-input sm:col-span-2" />
                    <button className="btn-primary px-3 py-1.5 text-sm sm:col-span-2">Record top-up</button></form>
                  <form action={pettyCount} className="grid gap-2 sm:grid-cols-2"><input type="hidden" name="fund_id" value={f.fund_id} />
                    <p className="text-sm font-semibold text-navy sm:col-span-2">Cash count</p>
                    <input name="counted" required inputMode="decimal" placeholder="Cash counted (KES)" aria-label="Cash counted" className="field-input" />
                    <input type="date" name="entry_date" defaultValue={today} aria-label="Date" className="field-input" />
                    <input name="note" maxLength={500} placeholder="Explain any difference (required if it differs)" aria-label="Explanation" className="field-input sm:col-span-2" />
                    <button className="btn-outline px-3 py-1.5 text-sm sm:col-span-2">Record count</button></form>
                </div>
              )}
              {mine.length > 0 && (
                <ul className="divide-y divide-grey-200 border-t border-grey-200 text-sm">{mine.map((e) => (
                  <li key={e.id} className="flex flex-wrap justify-between gap-2 py-2"><div><span className="font-medium text-navy">{KIND[e.kind] ?? e.kind}</span><span className="text-grey-500"> · {day(e.entry_date)}</span>{e.note && <p className="break-words text-xs text-charcoal">{e.note}</p>}</div>
                    <strong className={Number(e.amount) < 0 ? "text-red-700" : "text-green-800"}>{Number(e.amount) < 0 ? "-" : "+"}{money(Math.abs(Number(e.amount)))}</strong></li>))}</ul>
              )}
            </Panel>
          );
        })}
        <Panel title="Create a petty cash fund">
          <form action={addPettyFund} className="grid gap-3 text-sm sm:grid-cols-2 lg:grid-cols-4">
            <label><span className="field-label">Name</span><input name="name" required maxLength={80} placeholder="e.g. Front office float" className="field-input" /></label>
            <label><span className="field-label">Department</span><select name="department_id" className="field-input"><option value="">None</option>{[...maps.dept].map(([k, n]) => <option key={k} value={k}>{n}</option>)}</select></label>
            <label><span className="field-label">Float (KES)</span><input name="float_amount" inputMode="decimal" defaultValue="0" className="field-input" /></label>
            <label><span className="field-label">Alert at or below (KES)</span><input name="low_balance_alert" inputMode="decimal" defaultValue="0" className="field-input" /></label>
            <div className="sm:col-span-2 lg:col-span-4"><button className="btn-primary px-4 py-2 text-sm">Create fund</button></div>
          </form>
        </Panel>
        {active.length === 0 && list.length > 0 && <p className="text-xs text-grey-500">All funds are inactive.</p>}
      </div>
    </>
  );
}

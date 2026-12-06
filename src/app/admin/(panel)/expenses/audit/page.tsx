import Link from "next/link";
import { PageHeader, Panel } from "@/components/admin/ui";
import { requirePermission } from "@/lib/auth/session";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { EVENT_LABEL, stamp } from "@/lib/expenses";

export const metadata = { title: "Expense audit trail" };
export const dynamic = "force-dynamic";

type Ev = { id: number; expense_id: string | null; action: string; detail: Record<string, unknown> | null; actor_email: string | null; at: string };

/** The append-only event trail across all expenses. Entries cannot be edited or deleted, even by an administrator. */
export default async function AuditTrail({ searchParams }: { searchParams: Promise<{ action?: string }> }) {
  const sp = await searchParams;
  await requirePermission("expenses.audit", "expenses");
  const sb = await createSupabaseServerClient();
  let q = sb.from("exp_events").select("id, expense_id, action, detail, actor_email, at").order("at", { ascending: false }).limit(300);
  if (sp.action && sp.action in EVENT_LABEL) q = q.eq("action", sp.action);
  const { data } = await q;
  const events = (data ?? []) as Ev[];
  const ids = [...new Set(events.map((e) => e.expense_id).filter(Boolean))] as string[];
  const { data: nums } = ids.length ? await sb.from("exp_expenses").select("id, number").in("id", ids) : { data: [] };
  const num = new Map(((nums ?? []) as { id: string; number: string }[]).map((n) => [n.id, n.number]));
  return (
    <>
      <PageHeader title="Expense audit trail" description="Every action on every expense: recording, uploads, verification, approvals, payments, and each time a document is opened or downloaded. Entries are permanent." />
      <form action="/admin/expenses/audit" className="mb-4 flex gap-2 text-sm">
        <select name="action" defaultValue={sp.action ?? ""} aria-label="Action" className="field-input w-auto"><option value="">All actions</option>{Object.entries(EVENT_LABEL).map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select>
        <button className="btn-outline px-3 py-1.5 text-sm">Filter</button>
      </form>
      <Panel>
        {events.length === 0 ? <p className="text-sm text-grey-500">No events.</p> : (
          <ul className="divide-y divide-grey-200 text-sm">{events.map((e) => {
            const why = (e.detail?.reason ?? e.detail?.note ?? null) as string | null;
            return <li key={e.id} className="py-2.5"><p><span className="font-medium text-navy">{EVENT_LABEL[e.action] ?? e.action}</span>{e.expense_id && <> · <Link href={`/admin/expenses/${e.expense_id}`} className="text-teal-dark underline underline-offset-2">{num.get(e.expense_id) ?? "expense"}</Link></>}</p>
              <p className="text-xs text-grey-500">{stamp(e.at)}{e.actor_email ? ` · ${e.actor_email}` : " · system"}</p>{why && <p className="break-words text-charcoal">{why}</p>}</li>;
          })}</ul>
        )}
      </Panel>
    </>
  );
}

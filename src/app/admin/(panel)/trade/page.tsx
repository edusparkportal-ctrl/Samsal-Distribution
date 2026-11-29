import Link from "next/link";
import { Flash } from "@/components/admin/Flash";
import { Badge, Panel, StatCard } from "@/components/admin/ui";
import { requirePermission } from "@/lib/auth/session";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { BRAND, CHAIN_LABEL, GROUP_LABEL, STATUS_LABEL, STATUS_TONE, money, when, type TradeDoc } from "@/lib/trade";
import { TradeHeader, blueBtn, blueStyle } from "./TradeHeader";
import { loadTypes } from "./data";

export const metadata = { title: "Trade documents" };
export const dynamic = "force-dynamic";

type Overview = {
  pending_approvals: number; oldest_pending_days: number; pending_by_type: Record<string, number>; drafts: number; rejected: number; issued_open: number; completed_30d: number;
  chains: Record<string, { open: number; completed: number; draft: number }>; activity: { day: string; n: number }[]; active_reservations: number;
  money: { receivable: number; receivable_overdue: number; receivable_overdue_count: number; payable: number; payable_overdue: number; payable_overdue_count: number;
    vouchers_unpaid_count: number; vouchers_unpaid_amount: number; credits_30d: number; refunds_30d: number } | null;
  tenders: { deadlines: { id: string; reference: string; title: string; procuring_entity: string; submission_deadline: string; bid_status: string }[]; missed_deadlines: number;
    awaiting_award: number; won: number; lost: number; overdue_lines: number; due_soon_lines: number } | null;
};

export default async function TradeDashboard({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string }> }) {
  const sp = await searchParams;
  const ctx = await requirePermission("trade.view", "trade");
  const sb = await createSupabaseServerClient();
  const types = await loadTypes();
  const [{ data: dash }, { data: pending }, { data: recent }] = await Promise.all([
    sb.rpc("trade_overview"),
    sb.from("trade_docs").select("id, number, doc_type, title, total, currency, created_at").eq("status", "pending_approval").order("created_at").limit(10),
    sb.from("trade_docs").select("id, number, doc_type, title, status, total, currency, created_at").order("created_at", { ascending: false }).limit(12),
  ]);
  const d = (dash ?? {}) as Partial<Overview>;
  const m = d.money ?? null, tn = d.tenders ?? null;
  const { data: counts } = await sb.from("trade_docs").select("doc_type").is("deleted_at", null).neq("status", "cancelled").limit(5000);
  const byType: Record<string, number> = {};
  for (const r of (counts ?? []) as { doc_type: string }[]) byType[r.doc_type] = (byType[r.doc_type] ?? 0) + 1;
  const peak = Math.max(1, ...(d.activity ?? []).map((x) => x.n));
  const typeName = new Map(types.map((t) => [t.key, t.name]));
  const groups = Object.keys(GROUP_LABEL).map((g) => ({ g, items: types.filter((t) => t.module_group === g) })).filter((x) => x.items.length);
  const chains = Array.from(new Set(types.map((t) => t.chain)));
  return (
    <>
      <TradeHeader title="Operations dashboard" subtitle="Approvals, completed work, money owed and tender deadlines across every trading and operations document."
        actions={<Link href="/admin/trade/archive" className={blueBtn} style={blueStyle}>Search the archive</Link>} />
      <Flash ok={sp.ok} error={sp.error} />
      <div className="mb-6 grid grid-cols-2 gap-4 lg:grid-cols-4">
        <StatCard label="Awaiting approval" value={Number(d.pending_approvals ?? 0)} hint={Number(d.oldest_pending_days ?? 0) > 0 ? `Oldest waiting ${d.oldest_pending_days} day(s)` : undefined} href="/admin/approvals" />
        <StatCard label="Drafts in progress" value={Number(d.drafts ?? 0)} hint={Number(d.rejected ?? 0) > 0 ? `${d.rejected} rejected, to be corrected` : undefined} href="/admin/trade/archive?status=draft" />
        <StatCard label="Issued, still open" value={Number(d.issued_open ?? 0)} href="/admin/trade/archive?status=issued" />
        <StatCard label="Completed (30 days)" value={Number(d.completed_30d ?? 0)} href="/admin/trade/archive?status=completed" />
      </div>

      {m && (
        <div className="mb-6 grid grid-cols-2 gap-4 lg:grid-cols-4">
          <StatCard label="Customers owe us" value={money(m.receivable)} hint={m.receivable_overdue_count > 0 ? `${money(m.receivable_overdue)} overdue (${m.receivable_overdue_count} invoice${m.receivable_overdue_count === 1 ? "" : "s"})` : "Nothing overdue"} href="/admin/finance/invoices" />
          <StatCard label="We owe suppliers" value={money(m.payable)} hint={m.payable_overdue_count > 0 ? `${money(m.payable_overdue)} overdue (${m.payable_overdue_count} bill${m.payable_overdue_count === 1 ? "" : "s"})` : "Nothing overdue"} href="/admin/finance/bills" />
          <StatCard label="Payment vouchers unpaid" value={m.vouchers_unpaid_count} hint={money(m.vouchers_unpaid_amount)} href="/admin/trade/archive?type=payment_voucher&status=issued" />
          <StatCard label="Credits / refunds (30 days)" value={money(m.credits_30d)} hint={`${money(m.refunds_30d)} refunded`} href="/admin/trade/chain/returns" />
        </div>
      )}

      <div className="mb-6 grid gap-6 lg:grid-cols-2">
        <Panel title="Where the work is">
          <ul className="space-y-3 text-sm">
            {chains.map((c) => { const v = d.chains?.[c] ?? { open: 0, completed: 0, draft: 0 }; const tot = Math.max(1, v.open + v.completed + v.draft);
              return (
                <li key={c}>
                  <div className="mb-1 flex justify-between"><Link href={`/admin/trade/chain/${c}`} className="font-medium text-navy hover:underline">{CHAIN_LABEL[c] ?? c}</Link>
                    <span className="text-xs text-grey-500">{v.draft} draft · {v.open} open · {v.completed} done (30d)</span></div>
                  <div className="flex h-2.5 overflow-hidden rounded bg-grey-100" title={`${v.draft} draft, ${v.open} open, ${v.completed} completed in 30 days`}>
                    <span style={{ width: `${(v.draft / tot) * 100}%`, background: "#9AA5B1" }} /><span style={{ width: `${(v.open / tot) * 100}%`, background: BRAND.blue }} /><span style={{ width: `${(v.completed / tot) * 100}%`, background: BRAND.gold }} />
                  </div>
                </li>); })}
          </ul>
          <p className="mt-3 text-xs text-grey-500">Grey: drafts. Blue: issued or awaiting approval. Gold: completed in the last 30 days.</p>
        </Panel>
        <Panel title="Documents created, last 14 days">
          <div className="flex h-28 items-end gap-1" role="img" aria-label="Documents created per day for the last 14 days">
            {(d.activity ?? []).map((x) => (
              <div key={x.day} className="flex flex-1 flex-col items-center justify-end" title={`${x.day}: ${x.n}`}>
                <span className="w-full rounded-t" style={{ height: `${Math.max(2, (x.n / peak) * 100)}%`, background: x.n ? BRAND.blue : "#E3E7EB" }} />
              </div>))}
          </div>
          <div className="mt-1 flex justify-between text-[10px] text-grey-500"><span>{(d.activity ?? [])[0]?.day.slice(5)}</span><span>today</span></div>
          {Number(d.active_reservations ?? 0) > 0 && <p className="mt-2 text-xs text-grey-500">{d.active_reservations} stock reservation(s) currently holding stock.</p>}
        </Panel>
      </div>

      {tn && (
        <Panel title="Tenders" className="mb-6">
          <div className="grid gap-6 lg:grid-cols-3">
            <div>
              <h3 className="mb-2 text-xs font-semibold uppercase tracking-wide text-grey-500">Bid deadlines (next 30 days)</h3>
              {tn.deadlines.length === 0 ? <p className="text-sm text-grey-500">No deadlines coming up.</p> : (
                <ul className="space-y-1.5 text-sm">{tn.deadlines.map((t) => (
                  <li key={t.id}><Link href="/admin/tenders" className="font-medium text-navy hover:underline">{t.reference}</Link> <span className="text-grey-500">{t.title}</span><br /><span className="text-xs text-grey-500">{t.procuring_entity} · closes {when(t.submission_deadline)} · {t.bid_status}</span></li>))}</ul>
              )}
              {tn.missed_deadlines > 0 && <p className="mt-2 text-xs font-semibold text-red-600">{tn.missed_deadlines} tender(s) passed their deadline without a submission.</p>}
            </div>
            <div className="text-sm">
              <h3 className="mb-2 text-xs font-semibold uppercase tracking-wide text-grey-500">Results</h3>
              <p>Awaiting the award: <strong>{tn.awaiting_award}</strong></p><p>Won: <strong>{tn.won}</strong> · Lost: <strong>{tn.lost}</strong></p>
              <Link href="/admin/trade/chain/tenders" className="mt-2 inline-block text-xs underline">Open the tender chain</Link>
            </div>
            <div className="text-sm">
              <h3 className="mb-2 text-xs font-semibold uppercase tracking-wide text-grey-500">Contract deliveries</h3>
              <p className={tn.overdue_lines > 0 ? "font-semibold text-red-600" : ""}>Overdue lines: {tn.overdue_lines}</p><p>Due in the next 7 days: <strong>{tn.due_soon_lines}</strong></p>
              <Link href="/admin/trade/archive?type=delivery_schedule&status=issued" className="mt-2 inline-block text-xs underline">Open the delivery schedules</Link>
            </div>
          </div>
        </Panel>
      )}

      <div className="mb-6 grid gap-6 lg:grid-cols-2">
        <Panel title={`Waiting for approval (${(pending ?? []).length})`}>
          {(pending ?? []).length === 0 ? <p className="text-sm text-grey-500">Nothing is waiting.</p> : (
            <ul className="divide-y divide-grey-200 text-sm">{(pending ?? []).map((p: { id: string; number: string; doc_type: string; title: string | null; total: number; currency: string }) => (
              <li key={p.id} className="flex items-center justify-between gap-3 py-2"><Link href={`/admin/trade/doc/${p.id}`} className="min-w-0 font-medium text-navy underline-offset-2 hover:underline">{typeName.get(p.doc_type)} {p.number}{p.title ? ` · ${p.title}` : ""}</Link><span className="shrink-0 text-grey-500">{money(p.total, p.currency)}</span></li>
            ))}</ul>
          )}
          <p className="mt-3 text-xs text-grey-500">Approvers decide on the <Link href="/admin/approvals" className="underline">Approvals</Link> page.</p>
        </Panel>
        <Panel title="Latest documents">
          <ul className="divide-y divide-grey-200 text-sm">{(recent ?? []).map((r: Pick<TradeDoc, "id" | "number" | "doc_type" | "title" | "status" | "total" | "currency" | "created_at">) => (
            <li key={r.id} className="flex items-center justify-between gap-3 py-2">
              <Link href={`/admin/trade/doc/${r.id}`} className="min-w-0 truncate font-medium text-navy hover:underline">{typeName.get(r.doc_type)} {r.number}</Link>
              <span className="flex shrink-0 items-center gap-2"><Badge tone={STATUS_TONE[r.status]}>{STATUS_LABEL[r.status]}</Badge><span className="hidden text-xs text-grey-500 sm:inline">{when(r.created_at)}</span></span>
            </li>))}
            {(recent ?? []).length === 0 && <li className="py-2 text-grey-500">No documents yet. Start with a purchase requisition below.</li>}
          </ul>
        </Panel>
      </div>

      <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
        {groups.map(({ g, items }) => (
          <section key={g} className="card overflow-hidden">
            <h2 className="px-4 py-2.5 text-sm font-bold text-white" style={{ background: BRAND.black, borderBottom: `2px solid ${BRAND.gold}` }}>{GROUP_LABEL[g]}</h2>
            <ul className="divide-y divide-grey-200 text-sm">
              {items.map((t) => (
                <li key={t.key} className="flex items-center justify-between gap-2 px-4 py-2">
                  <Link href={`/admin/trade/archive?type=${t.key}`} className="min-w-0 truncate text-navy hover:underline">{t.name}</Link>
                  <span className="flex shrink-0 items-center gap-2">
                    <span className="text-xs text-grey-500">{byType[t.key] ?? 0}</span>
                    {(ctx.has(t.permission as never) || ctx.isSuper) && <Link href={`/admin/trade/new?type=${t.key}`} className="rounded px-2 py-0.5 text-xs font-semibold text-black" style={{ background: BRAND.gold }}>New</Link>}
                  </span>
                </li>))}
            </ul>
          </section>
        ))}
      </div>
    </>
  );
}

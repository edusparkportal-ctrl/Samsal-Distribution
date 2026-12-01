import { notFound } from "next/navigation";
import { Flash } from "@/components/admin/Flash";
import { requirePermission } from "@/lib/auth/session";
import { isUuid } from "@/lib/admin/forms";
import { TradeHeader } from "../TradeHeader";
import { DocForm } from "../DocForm";
import { buildStatement } from "../actions";
import { goldBtn, goldStyle } from "../TradeHeader";
import { loadFormLists, loadTypes } from "../data";
import { todayInNairobi } from "@/lib/validation";

export const metadata = { title: "New trade document" };
export const dynamic = "force-dynamic";

export default async function NewDoc({ searchParams }: { searchParams: Promise<{ type?: string; parent?: string; ok?: string; error?: string }> }) {
  const sp = await searchParams;
  const ctx = await requirePermission("trade.view", "trade");
  const types = await loadTypes();
  const type = types.find((t) => t.key === sp.type);
  if (!type) notFound();
  if (!ctx.isSuper && !ctx.has(type.permission as never) && !ctx.has("trade.manage")) return <p className="text-sm">You do not have permission to prepare this document.</p>;
  const lists = await loadFormLists();
  return (
    <>
      <TradeHeader title={`New ${type.name}`} subtitle={type.description ?? undefined} />
      <Flash ok={sp.ok} error={sp.error} />
      {type.key === "customer_statement" ? (
        <form action={buildStatement} className="card grid gap-4 p-5 sm:grid-cols-3">
          <label className="text-sm sm:col-span-3"><span className="mb-1 block text-xs font-medium text-grey-500">Customer</span>
            <select name="customer_id" className="w-full rounded border border-grey-300 px-3 py-2 text-sm"><option value="">Choose a customer</option>{lists.customers.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}</select></label>
          <label className="text-sm"><span className="mb-1 block text-xs font-medium text-grey-500">From</span><input type="date" name="from" required defaultValue={todayInNairobi(new Date(Date.now() - 30 * 864e5))} className="w-full rounded border border-grey-300 px-3 py-2 text-sm" /></label>
          <label className="text-sm"><span className="mb-1 block text-xs font-medium text-grey-500">To</span><input type="date" name="to" required defaultValue={todayInNairobi()} className="w-full rounded border border-grey-300 px-3 py-2 text-sm" /></label>
          <div className="flex items-end"><button className={goldBtn} style={goldStyle}>Prepare statement</button></div>
          <p className="text-xs text-grey-500 sm:col-span-3">The statement is built from the issued invoices and recorded payments. It shows the balance brought forward, each invoice and payment, and the closing balance.</p>
        </form>
      ) : (
      <DocForm type={type} parent={sp.parent && isUuid(sp.parent) ? sp.parent : undefined} {...lists} />
      )}
    </>
  );
}

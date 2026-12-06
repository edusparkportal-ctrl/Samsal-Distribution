import { Flash } from "@/components/admin/Flash";
import { PageHeader, Panel } from "@/components/admin/ui";
import { requirePermission } from "@/lib/auth/session";
import { todayInNairobi } from "@/lib/validation";
import { createExpense } from "../actions";
import { ExpenseForm } from "../ExpenseForm";
import { loadLookups } from "../data";

export const metadata = { title: "Record an expense" };
export const dynamic = "force-dynamic";

export default async function NewExpense({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string }> }) {
  const sp = await searchParams;
  await requirePermission("expenses.record", "expenses");
  const lookups = await loadLookups();
  return (
    <>
      <PageHeader title="Record an expense" description="Enter the details first. On the next screen you upload the clear, scanned, signed and stamped PDF that supports it; the expense cannot be submitted without it." />
      <Flash ok={sp.ok} error={sp.error} />
      <Panel><ExpenseForm action={createExpense} lookups={lookups} submitLabel="Save as draft and continue" today={todayInNairobi()} /></Panel>
    </>
  );
}

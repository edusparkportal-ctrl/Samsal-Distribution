import { NextResponse } from "next/server";
import { checkPermission, requireStepUp } from "@/lib/auth/session";
import { logSecurityEvent } from "@/lib/security/events";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { todayInNairobi } from "@/lib/validation";
import { pdfLogo } from "@/lib/brand-logo";
import { buildXlsx } from "@/lib/xlsx";
import { REPORT_HEADERS, buildExpenseReportPdf, reportCells, summarise, type ReportRow } from "@/lib/expenses-pdf";

export const dynamic = "force-dynamic";
const DATE = /^\d{4}-\d{2}-\d{2}$/, UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const STATUSES = ["draft", "submitted", "approved", "rejected", "cancelled", "missing", "uploaded", "pending_review", "verified", "correction_requested", "unpaid", "pending_approval", "paid"];

/** PDF or Excel expense report. Needs the reports permission and a fresh authenticator code; the database function checks the permission again and the download is logged. */
export async function GET(req: Request) {
  const url = new URL(req.url);
  const auth = await checkPermission("expenses.reports", "expenses");
  if (!auth.ok) return new NextResponse(auth.error, { status: 403 });
  const ctx = await requireStepUp(`${url.pathname}${url.search}`);
  const format = url.searchParams.get("format") === "xlsx" ? "xlsx" : "pdf";
  const today = todayInNairobi();
  const from = url.searchParams.get("from") ?? "", to = url.searchParams.get("to") ?? today;
  if (!DATE.test(from) || !DATE.test(to)) return new NextResponse("Choose the dates.", { status: 400 });
  const dept = url.searchParams.get("department") ?? "", cat = url.searchParams.get("category") ?? "", status = url.searchParams.get("status") ?? "";
  const sb = await createSupabaseServerClient();
  const { data, error } = await sb.rpc("exp_report_rows", { p_from: from, p_to: to, p_department: UUID.test(dept) ? dept : null, p_category: UUID.test(cat) ? cat : null, p_status: STATUSES.includes(status) ? status : null });
  if (error) return new NextResponse(error.message.slice(0, 200), { status: 400 });
  const rows = (data ?? []) as ReportRow[];
  await logSecurityEvent("export_data", { actor: ctx.userId, detail: { what: `expense report ${format}:${rows.length} rows` } });
  const headers = { "Cache-Control": "private, no-store", "X-Content-Type-Options": "nosniff" };
  const base = `samsal-expense-report-${from}_to_${to}`;
  if (format === "xlsx") {
    const money = [9];
    const sheets = [
      { name: "Expenses", headers: REPORT_HEADERS, rows: rows.map(reportCells), money },
      { name: "By department", headers: ["Department", "Approved count", "Spending (KES)", "Paid (KES)", "Unpaid (KES)"], rows: summarise(rows, (r) => r.department).map((i) => [i.name, i.count, i.spent, i.paid, i.unpaid]), money: [2, 3, 4] },
      { name: "By category", headers: ["Category", "Approved count", "Spending (KES)", "Paid (KES)", "Unpaid (KES)"], rows: summarise(rows, (r) => r.category).map((i) => [i.name, i.count, i.spent, i.paid, i.unpaid]), money: [2, 3, 4] },
    ];
    return new NextResponse(new Uint8Array(buildXlsx(sheets)), { headers: { ...headers, "Content-Type": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", "Content-Disposition": `attachment; filename="${base}.xlsx"` } });
  }
  const { data: co } = await sb.from("company_settings").select("registered_name").eq("id", 1).maybeSingle();
  const filters = [dept && UUID.test(dept) ? "one department" : "", cat && UUID.test(cat) ? "one category" : "", STATUSES.includes(status) ? `status ${status.replace(/_/g, " ")}` : ""].filter(Boolean);
  const pdf = buildExpenseReportPdf(rows, { company: (co as { registered_name?: string } | null)?.registered_name ?? "SAMSAL Supply & Distribution Limited", from, to, filters, generatedBy: ctx.email ?? "staff", logo: await pdfLogo() });
  return new NextResponse(new Uint8Array(pdf), { headers: { ...headers, "Content-Type": "application/pdf", "Content-Disposition": `attachment; filename="${base}.pdf"` } });
}

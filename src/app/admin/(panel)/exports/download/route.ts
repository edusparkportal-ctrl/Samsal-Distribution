import { NextResponse } from "next/server";
import { checkPermission, requireStepUp } from "@/lib/auth/session";
import { toCsv } from "@/lib/csv";
import { logSecurityEvent } from "@/lib/security/events";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { todayInNairobi } from "@/lib/validation";
import type { ModuleKey } from "@/lib/modules";
import type { Permission } from "@/lib/auth/permissions";

export const dynamic = "force-dynamic";

const DATE = /^\d{4}-\d{2}-\d{2}$/;
type Row = Record<string, unknown>;

const EXPORTS: Record<string, { permission: Permission; module: ModuleKey; file: string; headers: string[]; keys: string[] }> = {
  transactions: {
    permission: "finance.export", module: "finance", file: "transactions",
    headers: ["Date", "Type", "Category", "Amount", "Currency", "Description", "Counterparty", "Reference", "Source", "Recorded by"],
    keys: ["txn_date", "kind", "category", "amount", "currency", "description", "counterparty", "reference", "source", "recorded_by"],
  },
  employees: {
    permission: "people.export", module: "people", file: "employees",
    headers: ["Employee no", "Full name", "Work email", "Phone", "Department", "Job title", "Manager", "Employment type", "Status", "Hire date", "End date", "Location"],
    keys: ["employee_no", "full_name", "work_email", "phone", "department", "job_title", "manager", "employment_type", "status", "hire_date", "end_date", "location"],
  },
  payroll: {
    permission: "people.payroll_export", module: "people", file: "payroll",
    headers: ["Payroll run", "Period start", "Period end", "Run status", "Paid on", "Payment reference", "Employee no", "Employee", "Department", "Gross pay", "Deductions", "Net pay", "Note"],
    keys: ["run_reference", "period_start", "period_end", "run_status", "paid_on", "payment_reference", "employee_no", "employee_name", "department", "gross_pay", "deductions", "net_pay", "note"],
  },
};

/**
 * CSV downloads of transactions, employees and payroll. Each needs its own permission (assigned by the owner),
 * a fresh authenticator code, and is recorded in the security log. The data itself is read by database functions
 * that check the same permission again, so this route cannot widen anyone's access.
 */
export async function GET(req: Request) {
  const url = new URL(req.url);
  const type = url.searchParams.get("type") ?? "";
  const def = EXPORTS[type];
  if (!def) return new NextResponse("Unknown export.", { status: 400 });
  const auth = await checkPermission(def.permission, def.module);
  if (!auth.ok) return new NextResponse(auth.error, { status: 403 });
  const ctx = await requireStepUp(`${url.pathname}${url.search}`);

  const today = todayInNairobi();
  const from = url.searchParams.get("from") ?? "", to = url.searchParams.get("to") ?? today;
  const sb = await createSupabaseServerClient();
  let res;
  if (type === "transactions") {
    if (!DATE.test(from) || !DATE.test(to)) return new NextResponse("Choose the dates.", { status: 400 });
    const kind = url.searchParams.get("kind");
    res = await sb.rpc("export_transactions", { p_from: from, p_to: to, p_kind: kind === "income" || kind === "expense" ? kind : null });
  } else if (type === "employees") {
    const st = url.searchParams.get("status");
    res = await sb.rpc("export_employees", { p_status: st === "active" || st === "on_notice" || st === "left" ? st : null });
  } else {
    if (!DATE.test(from) || !DATE.test(to)) return new NextResponse("Choose the dates.", { status: 400 });
    res = await sb.rpc("export_payroll", { p_from: from, p_to: to });
  }
  if (res.error) return new NextResponse(res.error.message.slice(0, 200), { status: 400 });
  const rows = (res.data ?? []) as Row[];
  await logSecurityEvent("export_data", { actor: ctx.userId, detail: { what: `${type}:${rows.length} rows` } });
  const body = toCsv(def.headers, rows.map((r) => def.keys.map((k) => r[k])));
  const name = `samsal-${def.file}-${type === "employees" ? today : `${from}_to_${to}`}.csv`;
  return new NextResponse(body, { headers: { "Content-Type": "text/csv; charset=utf-8", "Content-Disposition": `attachment; filename="${name}"`, "Cache-Control": "private, no-store", "X-Content-Type-Options": "nosniff" } });
}

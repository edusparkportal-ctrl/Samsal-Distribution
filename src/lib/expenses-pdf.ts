import { PdfDoc, type PdfImage } from "@/lib/pdf";
import { placeLogo } from "@/lib/brand-logo";
import { KIND_LABEL, METHOD_LABEL } from "@/lib/expenses";

export type ReportRow = {
  number: string; expense_date: string; kind: string; department: string; category: string; payee: string; description: string; reference: string; payment_method: string; amount: number;
  approval_status: string; doc_status: string; payment_status: string; due_date: string | null; paid_on: string | null; payment_reference: string; recorded_by: string; verified_by: string;
};
export type ReportMeta = { company: string; from: string; to: string; filters: string[]; generatedBy: string; logo?: PdfImage | null };

const NAVY: [number, number, number] = [20, 45, 78];
const GREY: [number, number, number] = [107, 120, 133];
const n2 = (n: number) => n.toLocaleString("en-KE", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const round = (n: number) => Math.round(n * 100) / 100;

/** Totals by a key, counting only approved (not draft, rejected or cancelled) expenses as spending. */
export function summarise(rows: ReportRow[], key: (r: ReportRow) => string) {
  const m = new Map<string, { spent: number; paid: number; unpaid: number; count: number }>();
  for (const r of rows) {
    if (r.approval_status !== "approved") continue;
    const k = key(r) || "-";
    const v = m.get(k) ?? { spent: 0, paid: 0, unpaid: 0, count: 0 };
    v.spent = round(v.spent + Number(r.amount)); v.count += 1;
    if (r.payment_status === "paid") v.paid = round(v.paid + Number(r.amount)); else if (r.payment_status !== "cancelled") v.unpaid = round(v.unpaid + Number(r.amount));
    m.set(k, v);
  }
  return [...m.entries()].map(([name, v]) => ({ name, ...v })).sort((a, b) => b.spent - a.spent);
}

export function buildExpenseReportPdf(rows: ReportRow[], meta: ReportMeta): Buffer {
  const doc = new PdfDoc(`${meta.company}  |  Expense report ${meta.from} to ${meta.to}`);
  const L = doc.left, R = doc.right;
  doc.y -= 4;
  const lw = placeLogo(doc, meta.logo);
  if (!lw) doc.text(L, doc.y - 18, meta.company, 17, true, NAVY);
  doc.text(R, doc.y - 18, "EXPENSE REPORT", 16, true, [11, 143, 135], "r");
  doc.y -= lw ? 54 : 26;
  doc.para(`Period: ${meta.from} to ${meta.to}`, 10, true);
  if (meta.filters.length) doc.para(`Filters: ${meta.filters.join("; ")}`, 9, false, GREY);
  doc.para(`Prepared by ${meta.generatedBy}. Spending counts approved expenses only.`, 9, false, GREY);
  doc.gap(6); doc.rule(doc.y); doc.gap(8);

  const approved = rows.filter((r) => r.approval_status === "approved");
  const total = round(approved.reduce((s, r) => s + Number(r.amount), 0));
  const paid = round(approved.filter((r) => r.payment_status === "paid").reduce((s, r) => s + Number(r.amount), 0));
  const pending = round(rows.filter((r) => r.approval_status === "submitted").reduce((s, r) => s + Number(r.amount), 0));
  doc.para(`Total spending KES ${n2(total)}   |   Paid KES ${n2(paid)}   |   Approved, unpaid KES ${n2(round(total - paid))}   |   Awaiting approval KES ${n2(pending)}`, 10, true, NAVY);
  doc.gap(8);

  const sumTable = (title: string, items: ReturnType<typeof summarise>) => {
    if (!items.length) return;
    doc.ensure(60 + items.length * 14);
    doc.text(L, doc.y - 10, title, 10, true, NAVY); doc.y -= 14;
    const c = [0, 60, 100, 100, 100]; c[0] = doc.width - (60 + 100 + 100 + 100);
    doc.table([title.replace("By ", "").replace(/^./, (ch) => ch.toUpperCase()), "Count", "Spending", "Paid", "Unpaid"], items.map((i) => [i.name, String(i.count), n2(i.spent), n2(i.paid), n2(i.unpaid)]), c, ["l", "r", "r", "r", "r"]);
    doc.gap(8);
  };
  sumTable("By department", summarise(rows, (r) => r.department));
  sumTable("By category", summarise(rows, (r) => r.category));

  doc.ensure(60);
  doc.text(L, doc.y - 10, `All expenses (${rows.length})`, 10, true, NAVY); doc.y -= 14;
  const c = [86, 58, 0, 92, 64, 80]; c[2] = doc.width - (86 + 58 + 92 + 64 + 80);
  doc.table(["Number", "Date", "Payee / description", "Category", "Amount", "Status"],
    rows.map((r) => [r.number, r.expense_date, `${r.payee ? r.payee + ": " : ""}${r.description}`, r.category, n2(Number(r.amount)),
      r.payment_status === "paid" ? "Paid" : r.approval_status === "approved" ? `Approved, ${r.doc_status === "verified" ? "verified" : "unverified"}` : r.approval_status === "submitted" ? "Awaiting approval" : r.approval_status]),
    c, ["l", "l", "l", "l", "r", "l"], 8);
  if (!rows.length) doc.para("No expenses match these filters.", 10, false, GREY);
  return doc.build();
}

export const REPORT_HEADERS = ["Number", "Date", "Type", "Department", "Category", "Payee", "Description", "Reference", "Payment method", "Amount (KES)", "Approval", "Document", "Payment", "Due date", "Paid on", "Payment reference", "Recorded by", "Verified by"];
export const reportCells = (r: ReportRow) => [r.number, r.expense_date, KIND_LABEL[r.kind] ?? r.kind, r.department, r.category, r.payee, r.description, r.reference, METHOD_LABEL[r.payment_method] ?? r.payment_method,
  Number(r.amount), r.approval_status, r.doc_status.replace(/_/g, " "), r.payment_status.replace(/_/g, " "), r.due_date ?? "", r.paid_on ?? "", r.payment_reference, r.recorded_by, r.verified_by];

"use server";

import { createHash } from "node:crypto";
import { revalidatePath } from "next/cache";
import { checkPermission, checkStepUp } from "@/lib/auth/session";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { dbError, flash, isUuid, str } from "@/lib/admin/forms";
import { isDate, num } from "@/lib/finance/format";
import { EXPENSE_PATH_RE, looksLikePdf } from "@/lib/expenses";

const HOME = "/admin/expenses";
const METHODS = ["cash", "mpesa", "bank_transfer", "cheque", "card", "petty_cash"];
const KINDS = ["standard", "reimbursement", "petty_cash"];

/** Reads and checks the expense form. The database repeats every rule; this gives clear messages before it gets there. */
function payload(fd: FormData, back: string): Record<string, unknown> {
  const kind = str(fd, "kind", 20) || "standard";
  const amount = num(str(fd, "amount", 20));
  const date = str(fd, "expense_date", 10), due = str(fd, "due_date", 10);
  const method = kind === "petty_cash" ? "petty_cash" : str(fd, "payment_method", 20);
  const cat = str(fd, "category_id", 40), dept = str(fd, "department_id", 40);
  const supplier = str(fd, "supplier_id", 40), employee = str(fd, "employee_id", 40), fund = str(fd, "petty_fund_id", 40);
  if (!KINDS.includes(kind)) flash(back, "error", "Choose the type of expense.");
  if (!isUuid(cat) || !isUuid(dept)) flash(back, "error", "Choose a category and a department.");
  if (!(amount > 0) || amount > 1_000_000_000) flash(back, "error", "Enter an amount above zero.");
  if (!isDate(date)) flash(back, "error", "Choose the expense date.");
  if (due && !isDate(due)) flash(back, "error", "The due date is not valid.");
  if (!METHODS.includes(method)) flash(back, "error", "Choose how it is paid.");
  if (supplier && !isUuid(supplier)) flash(back, "error", "Invalid supplier.");
  if (kind === "reimbursement" && !isUuid(employee)) flash(back, "error", "Choose the employee to reimburse.");
  if (kind === "petty_cash" && !isUuid(fund)) flash(back, "error", "Choose the petty cash fund.");
  if (str(fd, "description", 500).length < 3) flash(back, "error", "Describe what the expense was for.");
  return {
    kind, expense_date: date, category_id: cat, department_id: dept, amount, payment_method: method,
    supplier_id: supplier || null, supplier_name: str(fd, "supplier_name", 160) || null, employee_id: kind === "reimbursement" ? employee : null,
    petty_fund_id: kind === "petty_cash" ? fund : null, reference: str(fd, "reference", 120) || null, description: str(fd, "description", 500), due_date: due || null,
  };
}

export async function createExpense(fd: FormData) {
  const a = await checkPermission("expenses.record", "expenses");
  if (!a.ok) flash(`${HOME}/new`, "error", a.error);
  const p = payload(fd, `${HOME}/new`);
  const sb = await createSupabaseServerClient();
  const { data, error } = await sb.rpc("exp_create", { p });
  if (error || !data) flash(`${HOME}/new`, "error", dbError(error));
  revalidatePath(HOME, "layout");
  flash(`${HOME}/${data}`, "ok", "Expense recorded as a draft. Upload the signed and stamped PDF, then submit it.");
}

export async function updateExpense(fd: FormData) {
  const id = str(fd, "id", 40), back = `${HOME}/${id}`;
  const a = await checkPermission("expenses.record", "expenses");
  if (!a.ok) flash(isUuid(id) ? back : HOME, "error", a.error);
  if (!isUuid(id)) flash(HOME, "error", "Invalid expense.");
  const p = payload(fd, back);
  const sb = await createSupabaseServerClient();
  const { error } = await sb.rpc("exp_update", { p_id: id, p });
  if (error) flash(back, "error", dbError(error));
  revalidatePath(HOME, "layout");
  flash(back, "ok", "Changes saved.");
}

export type DocResult = { ok: true; message: string } | { ok: false; error: string };

/**
 * Called after the browser has put a PDF into the private bucket. The server reads the real bytes back, checks that it is a
 * PDF, fingerprints it (SHA-256) and records the new version. Older versions are never touched.
 */
export async function registerExpenseDocument(input: { expenseId: string; path: string; originalName: string; attested: boolean; note: string }): Promise<DocResult> {
  const a = await checkPermission("expenses.record", "expenses");
  if (!a.ok) return { ok: false, error: a.error };
  const id = String(input.expenseId ?? ""), path = String(input.path ?? "");
  if (!isUuid(id) || !EXPENSE_PATH_RE.test(path)) return { ok: false, error: "Invalid upload." };
  if (input.attested !== true) return { ok: false, error: "Tick the box to confirm the PDF is clear, scanned, signed and stamped." };
  const sb = await createSupabaseServerClient();
  const { data: blob, error: dl } = await sb.storage.from("expense-docs").download(path);
  if (dl || !blob) return { ok: false, error: "The uploaded file could not be found. Please try again." };
  const bytes = new Uint8Array(await blob.arrayBuffer());
  if (!looksLikePdf(bytes)) return { ok: false, error: "That is not a valid PDF. Scan the signed and stamped document and save it as a PDF (1 KB to 15 MB)." };
  const sha = createHash("sha256").update(bytes).digest("hex");
  const name = String(input.originalName ?? "").split(/[\\/]/).pop()!.slice(0, 200) || "document.pdf";
  const { data, error } = await sb.rpc("exp_add_document", { p_expense: id, p_path: path, p_file_name: name, p_size: bytes.length, p_sha256: sha, p_attested: true, p_note: String(input.note ?? "").slice(0, 500) || null });
  if (error) return { ok: false, error: dbError(error) };
  revalidatePath(`${HOME}/${id}`);
  return { ok: true, message: `Version ${data} saved.` };
}

async function simple(fd: FormData, perm: "expenses.record" | "expenses.pay" | "expenses.verify", fn: string, args: (id: string) => Record<string, unknown>, okMsg: string, stepUp = false) {
  const id = str(fd, "id", 40), back = isUuid(id) ? `${HOME}/${id}` : HOME;
  const a = await checkPermission(perm, "expenses");
  if (!a.ok) flash(back, "error", a.error);
  if (!isUuid(id)) flash(HOME, "error", "Invalid expense.");
  if (stepUp) { const s = await checkStepUp(); if (!s.ok) flash(back, "error", s.error); }
  const sb = await createSupabaseServerClient();
  const { error } = await sb.rpc(fn, args(id));
  if (error) flash(back, "error", dbError(error));
  revalidatePath(HOME, "layout");
  flash(back, "ok", okMsg);
}

export async function submitExpense(fd: FormData) {
  await simple(fd, "expenses.record", "exp_submit", (id) => ({ p_id: id }), "Submitted. The document goes to verification and the expense to the approvers.");
}
export async function cancelExpense(fd: FormData) {
  const reason = str(fd, "reason", 300);
  if (reason.length < 5) flash(`${HOME}/${str(fd, "id", 40)}`, "error", "Give a reason for cancelling.");
  await simple(fd, "expenses.record", "exp_cancel", (id) => ({ p_id: id, p_reason: reason }), "Expense cancelled. It stays in the register for the record.");
}
export async function requestExpensePayment(fd: FormData) {
  await simple(fd, "expenses.pay", "exp_request_payment", (id) => ({ p_id: id }), "Payment requested. It now needs approval.");
}
export async function recordExpensePayment(fd: FormData) {
  const date = str(fd, "paid_on", 10);
  await simple(fd, "expenses.pay", "exp_record_payment", (id) => ({ p_id: id, p_reference: str(fd, "reference", 120), p_paid_on: isDate(date) ? date : null }),
    "Payment recorded and posted to the Finance ledger. The payment itself is made outside this system.", true);
}

/** Document verification: verify, reject or ask for a correction. A reason is mandatory for the last two. Needs a fresh authenticator code. */
export async function verifyExpense(fd: FormData) {
  const action = str(fd, "action", 10), reason = str(fd, "reason", 1000), back = str(fd, "back", 120) === "queue" ? `${HOME}/verify` : `${HOME}/${str(fd, "id", 40)}`;
  if (!["verify", "reject", "correct"].includes(action)) flash(back, "error", "Choose verify, reject or request a correction.");
  if (action !== "verify" && reason.length < 10) flash(back, "error", "A reason of at least 10 characters is required to reject or request a correction.");
  const id = str(fd, "id", 40);
  const a = await checkPermission("expenses.verify", "expenses");
  if (!a.ok) flash(back, "error", a.error);
  if (!isUuid(id)) flash(back, "error", "Invalid expense.");
  const s = await checkStepUp();
  if (!s.ok) flash(back, "error", s.error);
  const sb = await createSupabaseServerClient();
  const { error } = await sb.rpc("exp_verify", { p_id: id, p_action: action, p_reason: reason || null });
  if (error) flash(back, "error", dbError(error));
  revalidatePath(HOME, "layout");
  flash(back, "ok", action === "verify" ? "Document verified." : action === "reject" ? "Document rejected. The recorder has been told why." : "Correction requested. The recorder has been told what to fix.");
}

// ---------------- petty cash ----------------
const PETTY = `${HOME}/petty`;
export async function addPettyFund(fd: FormData) {
  const a = await checkPermission("expenses.petty", "expenses");
  if (!a.ok) flash(PETTY, "error", a.error);
  const name = str(fd, "name", 80), dept = str(fd, "department_id", 40), float = num(str(fd, "float_amount", 20) || "0"), low = num(str(fd, "low_balance_alert", 20) || "0");
  if (!name || !(float >= 0) || !(low >= 0)) flash(PETTY, "error", "Give the fund a name and valid amounts.");
  const sb = await createSupabaseServerClient();
  const { error } = await sb.from("exp_petty_funds").insert({ name, department_id: isUuid(dept) ? dept : null, float_amount: float, low_balance_alert: low });
  if (error) flash(PETTY, "error", dbError(error));
  revalidatePath(PETTY);
  flash(PETTY, "ok", "Fund created. Top it up to put cash in it.");
}
export async function pettyTopup(fd: FormData) {
  const a = await checkPermission("expenses.petty", "expenses");
  if (!a.ok) flash(PETTY, "error", a.error);
  const fund = str(fd, "fund_id", 40), amount = num(str(fd, "amount", 20)), date = str(fd, "entry_date", 10);
  if (!isUuid(fund) || !(amount > 0)) flash(PETTY, "error", "Choose a fund and enter an amount.");
  const sb = await createSupabaseServerClient();
  const { error } = await sb.rpc("exp_petty_topup", { p_fund: fund, p_amount: amount, p_note: str(fd, "note", 500), p_date: isDate(date) ? date : null });
  if (error) flash(PETTY, "error", dbError(error));
  revalidatePath(PETTY);
  flash(PETTY, "ok", "Top-up recorded.");
}
export async function pettyCount(fd: FormData) {
  const a = await checkPermission("expenses.petty", "expenses");
  if (!a.ok) flash(PETTY, "error", a.error);
  const fund = str(fd, "fund_id", 40), counted = num(str(fd, "counted", 20)), date = str(fd, "entry_date", 10);
  if (!isUuid(fund) || !(counted >= 0)) flash(PETTY, "error", "Choose a fund and enter the cash counted.");
  const sb = await createSupabaseServerClient();
  const { data, error } = await sb.rpc("exp_petty_count", { p_fund: fund, p_counted: counted, p_note: str(fd, "note", 500), p_date: isDate(date) ? date : null });
  if (error) flash(PETTY, "error", dbError(error));
  revalidatePath(PETTY);
  flash(PETTY, "ok", Number(data) === 0 ? "Count matches the book balance." : `Count recorded. Difference of KES ${Number(data).toFixed(2)} adjusted.`);
}

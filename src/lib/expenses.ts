/** Shared labels and types for the Expenses module. Statuses are three separate fields in the database. */
export const APPROVAL_LABEL: Record<string, string> = { draft: "Draft", submitted: "Awaiting approval", approved: "Approved", rejected: "Rejected", cancelled: "Cancelled" };
export const APPROVAL_TONE: Record<string, "grey" | "amber" | "green" | "red" | "teal"> = { draft: "grey", submitted: "amber", approved: "green", rejected: "red", cancelled: "grey" };
export const DOC_LABEL: Record<string, string> = { missing: "No document", uploaded: "Uploaded", pending_review: "Awaiting verification", verified: "Verified", rejected: "Rejected", correction_requested: "Correction requested" };
export const DOC_TONE: Record<string, "grey" | "amber" | "green" | "red" | "teal"> = { missing: "grey", uploaded: "teal", pending_review: "amber", verified: "green", rejected: "red", correction_requested: "amber" };
export const PAY_LABEL: Record<string, string> = { unpaid: "Unpaid", pending_approval: "Payment awaiting approval", approved: "Payment approved", paid: "Paid", rejected: "Payment rejected", cancelled: "Cancelled" };
export const PAY_TONE: Record<string, "grey" | "amber" | "green" | "red" | "teal"> = { unpaid: "grey", pending_approval: "amber", approved: "teal", paid: "green", rejected: "red", cancelled: "grey" };
export const METHOD_LABEL: Record<string, string> = { bank_transfer: "Bank transfer", mpesa: "M-Pesa", cash: "Cash", cheque: "Cheque", card: "Card", petty_cash: "Petty cash" };
export const KIND_LABEL: Record<string, string> = { standard: "Standard", reimbursement: "Employee reimbursement", petty_cash: "Petty cash" };
export const EVENT_LABEL: Record<string, string> = {
  created: "Recorded", edited: "Edited", document_uploaded: "Document uploaded", document_replaced: "Document replaced (new version)", submitted: "Submitted",
  document_verified: "Document verified", document_rejected: "Document rejected", document_correction_requested: "Correction requested", document_viewed: "Document opened",
  document_downloaded: "Document downloaded", approved: "Approved", rejected: "Rejected", approval_cancelled: "Approval withdrawn", payment_requested: "Payment requested",
  payment_approved: "Payment approved", payment_rejected: "Payment rejected", payment_request_cancelled: "Payment request withdrawn", paid: "Payment recorded", cancelled: "Cancelled",
  petty_topup: "Petty cash top-up", petty_count: "Petty cash count",
};

export type Expense = {
  id: string; number: string; kind: string; expense_date: string; category_id: string; department_id: string; amount: number; currency: string; payment_method: string;
  supplier_id: string | null; supplier_name: string | null; employee_id: string | null; petty_fund_id: string | null; reference: string | null; description: string; due_date: string | null;
  approval_status: string; doc_status: string; payment_status: string; doc_note: string | null; verified_by: string | null; verified_at: string | null; verified_version: number | null;
  submitted_at: string | null; approved_at: string | null; paid_on: string | null; payment_reference: string | null; created_by: string | null; created_at: string;
};
export const EXPENSE_COLS = "id, number, kind, expense_date, category_id, department_id, amount, currency, payment_method, supplier_id, supplier_name, employee_id, petty_fund_id, reference, description, due_date, approval_status, doc_status, payment_status, doc_note, verified_by, verified_at, verified_version, submitted_at, approved_at, paid_on, payment_reference, created_by, created_at";

export const PDF_MAX_BYTES = 15 * 1024 * 1024;
export const PDF_MIN_BYTES = 1024;
export const EXPENSE_PATH_RE = /^expense\/\d{6}\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}-[a-z0-9][a-z0-9._-]{0,120}$/;

/** A PDF starts with %PDF- and ends with %%EOF (allowing trailing whitespace). This catches renamed images and truncated uploads. */
export function looksLikePdf(bytes: Uint8Array): boolean {
  if (bytes.length < PDF_MIN_BYTES || bytes.length > PDF_MAX_BYTES) return false;
  const head = String.fromCharCode(...bytes.slice(0, 5));
  const tail = String.fromCharCode(...bytes.slice(Math.max(0, bytes.length - 1100)));
  return head === "%PDF-" && tail.includes("%%EOF");
}

export const stamp = (v: string | null | undefined) => (v ? new Date(v).toLocaleString("en-KE", { timeZone: "Africa/Nairobi", dateStyle: "medium", timeStyle: "short" }) : "");
export const kb = (n: number) => (n >= 1048576 ? `${(n / 1048576).toFixed(1)} MB` : `${Math.max(1, Math.round(n / 1024))} KB`);
export type DocRow = { id: string; version: number; file_name: string; size_bytes: number; sha256: string; note: string | null; uploaded_at: string; uploaded_by: string | null };

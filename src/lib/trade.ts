/**
 * Trade documents: shared types and the type-specific fields. The catalogue of document types, their order and
 * permissions lives in the database (doc_types, doc_flow); this file only describes how to show and fill them.
 */
/** Types whose form asks for a warehouse (stock is held in, taken from or received into it). */
export const WAREHOUSE_TYPES = ["grn", "stock_reservation", "picking_list", "packing_list", "delivery_note", "sales_return", "rejection_report", "stock_adjustment"];
export const BRAND = { black: "#0B0C0E", blue: "#2E5E8E", blueLight: "#5B8DBE", gold: "#C9A227", goldLight: "#E3C766" } as const;

export type DocType = {
  key: string; name: string; module_group: string; chain: string; prefix: string; step_no: number; party: "supplier" | "customer" | "none";
  permission: string; approval_subject: string | null; has_lines: boolean; has_prices: boolean; description: string | null;
};
export type TradeDoc = {
  id: string; doc_type: string; number: string; status: string; title: string | null; reference: string | null;
  supplier_id: string | null; customer_id: string | null; parent_id: string | null; root_id: string | null; po_id: string | null; bill_id: string | null;
  enquiry_id: string | null; quotation_id: string | null; sales_order_id: string | null; delivery_id: string | null; invoice_id: string | null; tender_id?: string | null;
  warehouse_id: string | null; currency: string; doc_date: string; due_date: string | null; total: number; notes: string | null;
  data: Record<string, string>; approval_id: string | null; created_by: string | null; issued_at: string | null; completed_at: string | null;
  cancel_reason: string | null; created_at: string;
};
export type TradeLine = {
  id: string; doc_id: string; line_no: number; product_id: string | null; variant_id: string | null; po_item_id: string | null;
  description: string; quantity: number; accepted_qty: number | null; unit_id: string | null; unit_price: number; note: string | null;
  delivery_date?: string | null; delivered_qty?: number;
};

export const STATUS_LABEL: Record<string, string> = {
  draft: "Draft", pending_approval: "Awaiting approval", approved: "Approved", rejected: "Rejected", issued: "Issued", completed: "Completed", cancelled: "Cancelled",
};
export const STATUS_TONE: Record<string, "grey" | "teal" | "amber" | "red" | "green" | "navy"> = {
  draft: "grey", pending_approval: "amber", approved: "teal", rejected: "red", issued: "navy", completed: "green", cancelled: "grey",
};
export const GROUP_LABEL: Record<string, string> = {
  procurement: "Procurement", sales: "Sales", warehouse: "Warehouse", logistics: "Logistics", finance: "Finance", quality: "Quality control", contracts: "Contracts",
};
export const CHAIN_LABEL: Record<string, string> = { purchasing: "Purchasing chain", sales: "Sales chain", returns: "Returns and adjustments", tenders: "Tenders" };

export type DataField = { key: string; label: string; kind?: "text" | "textarea" | "date" | "select"; options?: string[]; required?: boolean };
const METHODS = ["Bank transfer", "M-Pesa", "Cheque", "Cash"];
export const DATA_FIELDS: Record<string, DataField[]> = {
  purchase_requisition: [{ key: "department", label: "Requesting department" }, { key: "needed_by", label: "Needed by", kind: "date" }, { key: "reason", label: "Reason for the purchase", kind: "textarea" }],
  rfq: [{ key: "reply_by", label: "Reply by", kind: "date" }, { key: "delivery_terms", label: "Delivery requirements", kind: "textarea" }],
  supplier_quotation: [{ key: "valid_until", label: "Quotation valid until", kind: "date" }, { key: "payment_terms", label: "Payment terms" }, { key: "delivery_days", label: "Delivery time (days)" }],
  comparison_sheet: [{ key: "compared", label: "Quotations compared (supplier, price, terms)", kind: "textarea" }, { key: "chosen_supplier", label: "Chosen supplier" }, { key: "reason", label: "Reason for the choice", kind: "textarea" }],
  purchase_approval: [{ key: "justification", label: "Justification", kind: "textarea" }],
  purchase_order: [{ key: "payment_terms", label: "Payment terms" }, { key: "delivery_terms", label: "Delivery terms" }, { key: "delivery_address", label: "Deliver to", kind: "textarea" }],
  proforma_invoice: [{ key: "payment_terms", label: "Payment terms" }],
  payment_voucher: [{ key: "payee", label: "Payee" }, { key: "method", label: "Payment method", kind: "select", options: METHODS }, { key: "bank_details", label: "Bank / M-Pesa details", kind: "textarea" }, { key: "purpose", label: "Purpose" }],
  payment_confirmation: [{ key: "payment_reference", label: "Payment reference (bank or M-Pesa)", required: true }, { key: "method", label: "Payment method", kind: "select", options: METHODS }, { key: "paid_on", label: "Date paid", kind: "date" }],
  supplier_delivery_note: [{ key: "vehicle_reg", label: "Vehicle registration" }, { key: "driver_name", label: "Driver" }, { key: "received_by", label: "Received at gate by" }],
  grn: [{ key: "received_by", label: "Received by" }, { key: "condition_notes", label: "Condition of goods on arrival", kind: "textarea" }],
  inspection_report: [{ key: "result", label: "Overall result", kind: "select", options: ["pass", "partial", "fail"] }, { key: "inspector", label: "Inspector" }, { key: "findings", label: "Findings", kind: "textarea" }],
  supplier_tax_invoice: [{ key: "kra_pin", label: "Supplier KRA PIN" }],
  customer_enquiry: [{ key: "needed_by", label: "Needed by", kind: "date" }, { key: "delivery_location", label: "Delivery location" }, { key: "message", label: "Customer's message", kind: "textarea" }],
  sales_quotation: [{ key: "valid_until", label: "Valid until", kind: "date" }, { key: "payment_terms", label: "Payment terms" }, { key: "delivery_terms", label: "Delivery terms" }],
  customer_lpo: [{ key: "delivery_address", label: "Deliver to", kind: "textarea" }, { key: "payment_terms", label: "Payment terms" }],
  sales_order: [{ key: "delivery_address", label: "Deliver to", kind: "textarea" }, { key: "requested_date", label: "Requested delivery date", kind: "date" }],
  stock_reservation: [{ key: "hold_until", label: "Hold until", kind: "date" }],
  picking_list: [{ key: "picker", label: "Picked by" }, { key: "bin_notes", label: "Where to pick from", kind: "textarea" }],
  packing_list: [{ key: "packages", label: "Number of packages" }, { key: "packed_by", label: "Packed by" }, { key: "weight", label: "Total weight" }],
  delivery_note: [{ key: "vehicle_reg", label: "Vehicle registration" }, { key: "driver_name", label: "Driver" }, { key: "delivery_address", label: "Deliver to", kind: "textarea" }],
  proof_of_delivery: [{ key: "received_by", label: "Received by (full name)", required: true }, { key: "received_on", label: "Received on", kind: "date" }, { key: "condition", label: "Condition of goods on receipt", kind: "textarea" }],
  etims_invoice: [{ key: "kra_invoice_no", label: "KRA control unit invoice number", required: true }, { key: "cu_serial", label: "Control unit serial number" }, { key: "customer_pin", label: "Customer KRA PIN" }, { key: "vat_rate", label: "VAT rate (%)" }, { key: "qr_payload", label: "QR code text / verification link" }],
  payment_receipt: [{ key: "payment_reference", label: "Payment reference (M-Pesa code, bank ref, cheque no.)", required: true }, { key: "method", label: "Payment method", kind: "select", options: METHODS }, { key: "paid_on", label: "Date paid", kind: "date" }],
  customer_statement: [],
  tender_bid: [{ key: "bid_security", label: "Bid security (type, amount, validity)" }, { key: "validity_days", label: "Bid validity (days)" }, { key: "submission_method", label: "How it is submitted (portal, hand delivery...)" }, { key: "notes_to_evaluators", label: "Pricing notes", kind: "textarea" }],
  tender_award: [{ key: "outcome", label: "Result", kind: "select", options: ["won", "lost", "cancelled"], required: true }, { key: "award_date", label: "Award date", kind: "date" }, { key: "notes_result", label: "Feedback from the procuring entity", kind: "textarea" }],
  tender_contract: [{ key: "start_date", label: "Contract start", kind: "date", required: true }, { key: "end_date", label: "Contract end", kind: "date", required: true }, { key: "performance_bond", label: "Performance bond (amount, bank, expiry)" }, { key: "payment_terms", label: "Payment terms" }, { key: "signed_on", label: "Signed on", kind: "date" }],
  delivery_schedule: [{ key: "delivery_location", label: "Deliver to (location / institution)", kind: "textarea" }, { key: "contact_person", label: "Receiving contact person" }],
  sales_return: [{ key: "invoice_number", label: "Invoice number (e.g. INV-2026-00012)" }, { key: "return_reason", label: "Reason for the return", kind: "textarea" }, { key: "restock", label: "Put the goods back in stock?", kind: "select", options: ["yes", "no"] }, { key: "returned_by", label: "Brought back by" }],
  credit_note: [{ key: "invoice_number", label: "Invoice being credited", required: true }, { key: "vat_rate", label: "VAT rate (%)" }, { key: "reason", label: "Reason for the credit", kind: "textarea" }],
  refund: [{ key: "invoice_number", label: "Invoice being refunded", required: true }, { key: "payment_method", label: "How it is paid", kind: "select", options: ["bank", "mpesa", "cheque", "cash", "other"] }, { key: "payment_reference", label: "Payment reference (bank or M-Pesa)", required: true }, { key: "paid_on", label: "Date paid", kind: "date" }],
  rejection_report: [{ key: "reason", label: "Why the goods were rejected", kind: "textarea" }, { key: "inspector", label: "Inspector" }, { key: "action", label: "Action agreed with the supplier", kind: "select", options: ["credit", "replace", "return to supplier"] }],
  debit_note: [{ key: "bill_number", label: "Supplier bill being reduced (e.g. BILL-2026-00004)" }, { key: "vat_rate", label: "VAT rate (%)" }, { key: "reason", label: "Reason for the debit", kind: "textarea" }],
  stock_adjustment: [{ key: "direction", label: "Stock goes", kind: "select", options: ["increase", "decrease"], required: true }, { key: "reason", label: "Reason (count shortfall, damage, loss, found stock...)", kind: "textarea", required: true }],
};

export const money = (n: number | string, cur = "KES") => `${cur} ${Number(n).toLocaleString("en-KE", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
export const qtyFmt = (n: number | string) => { const v = Number(n); return Number.isInteger(v) ? String(v) : String(Number(v.toFixed(3))); };
export const when = (v: string | null) => (v ? new Date(v).toLocaleString("en-KE", { timeZone: "Africa/Nairobi", dateStyle: "medium", timeStyle: "short" }) : "");
export const one = <T,>(v: T | T[] | null): T | null => (Array.isArray(v) ? v[0] ?? null : v);

/** Read the numbered line inputs (l_desc_1 ...) of the document form into the JSON the database expects. */
export function readLines(fd: FormData, max = 60) {
  const out: Record<string, unknown>[] = [];
  const get = (k: string, n: number) => { const v = fd.get(`${k}_${n}`); return typeof v === "string" ? v.trim() : ""; };
  for (let i = 1; i <= max; i++) {
    const description = get("l_desc", i).slice(0, 300);
    if (!description) continue;
    out.push({
      description, quantity: get("l_qty", i) || "0", unit_price: get("l_price", i) || "0",
      variant_id: get("l_var", i) || null, product_id: get("l_prod", i) || null, po_item_id: get("l_po", i) || null,
      accepted_qty: get("l_acc", i) || null, delivery_date: get("l_date", i) || null, unit_id: get("l_unit", i) || null, note: get("l_note", i).slice(0, 200) || null,
    });
  }
  return out;
}

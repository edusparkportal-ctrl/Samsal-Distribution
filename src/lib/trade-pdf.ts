import { PdfDoc, wrap, type PdfImage } from "@/lib/pdf";
import { placeLogo } from "@/lib/brand-logo";
import { DATA_FIELDS, money, qtyFmt } from "@/lib/trade";

type RGB = [number, number, number];
const BLACK: RGB = [11, 12, 14], BLUE: RGB = [46, 94, 142], GOLD: RGB = [201, 162, 39], GREY: RGB = [107, 120, 133], WHITE: RGB = [255, 255, 255];

export type TradePdfData = {
  logo?: PdfImage | null;
  typeKey: string; typeName: string; number: string; status: string; title: string | null; reference: string | null; docDate: string; dueDate: string | null;
  currency: string; total: number; hasPrices: boolean; hasLines: boolean; notes: string | null; data: Record<string, string>; partyLabel: string | null; partyName: string | null;
  tenderRef?: string | null; parentNumber: string | null; poNumber: string | null; billNumber: string | null; issuedAt: string | null; preparedBy: string | null; generatedAt: string;
  company: { legalName: string; address: string | null; city: string | null; country: string | null; registrationDetails: string | null; taxPin: string | null; phone: string | null; email: string | null };
  lines: { description: string; quantity: number; accepted: number | null; unit: string | null; unitPrice: number; note?: string | null; deliveryDate?: string | null; delivered?: number }[];
  signatures: { role: string; name: string; at: string }[];
};

/** Branded (black, metallic blue, gold) PDF for any trade document. Same layout for every type; fields differ by type. */
export function buildTradePdf(d: TradePdfData): Buffer {
  const doc = new PdfDoc(`${d.company.legalName}  |  ${d.typeName} ${d.number}  |  generated ${d.generatedAt}`);
  const L = doc.left, R = doc.right;
  // header: logo (or company name) on the left, document type and number on the right, black and gold rules beneath
  const lw = placeLogo(doc, d.logo, 48, 210);
  if (!lw) doc.text(L, doc.y - 20, d.company.legalName, 15, true, BLACK);
  doc.text(R, doc.y - 16, d.typeName.toUpperCase(), 15, true, BLACK, "r");
  doc.text(R, doc.y - 34, d.number, 11, true, BLUE, "r");
  doc.y -= 56;
  doc.rect(L, doc.y - 3, doc.width, 3, BLACK);
  doc.rect(L, doc.y - 6, doc.width, 1.5, GOLD);
  doc.y -= 12;
  const addr = [d.company.address, d.company.city, d.company.country].filter(Boolean).join(", ");
  if (addr) doc.para(`${d.company.legalName}, ${addr}`, 8.5, false, GREY);
  const contact = [d.company.phone, d.company.email, d.company.registrationDetails, d.company.taxPin && `PIN: ${d.company.taxPin}`].filter(Boolean).join("   |   ");
  if (contact) doc.para(contact, 8.5, false, GREY);
  doc.gap(8);

  const colX = L + doc.width / 2, top = doc.y;
  let yl = top - 10, yr = top - 10;
  if (d.partyName) { doc.text(L, yl, d.partyLabel ?? "Party", 8, true, BLUE); yl -= 14; doc.text(L, yl, d.partyName, 11, true); yl -= 14; }
  if (d.title) { doc.text(L, yl, "Subject", 8, true, BLUE); yl -= 13; for (const ln of wrap(d.title, doc.width / 2 - 10, 10)) { doc.text(L, yl, ln, 10); yl -= 12; } }
  const meta: [string, string][] = [["Status", d.status], ["Date", d.docDate]];
  if (d.dueDate) meta.push(["Due / expected", d.dueDate]);
  if (d.reference) meta.push(["Their ref.", d.reference]);
  if (d.tenderRef) meta.push(["Tender", d.tenderRef]);
  if (d.parentNumber) meta.push(["Follows", d.parentNumber]);
  if (d.poNumber) meta.push(["Purchase order", d.poNumber]);
  if (d.billNumber) meta.push(["Supplier bill", d.billNumber]);
  if (d.issuedAt) meta.push(["Issued", d.issuedAt]);
  if (d.preparedBy) meta.push(["Prepared by", d.preparedBy]);
  for (const [k, v] of meta) { doc.text(colX, yr, k, 9, false, GREY); doc.text(colX + 84, yr, v, 9.5, true); yr -= 13; }
  doc.y = Math.min(yl, yr) - 8;

  const fields = (DATA_FIELDS[d.typeKey] ?? []).filter((f) => d.data[f.key] && f.key !== "qr_payload");
  for (const f of fields) { doc.para(f.label, 8, true, BLUE); doc.para(d.data[f.key], 9.5); doc.gap(3); }
  if (fields.length) doc.gap(4);

  const isStatement = d.typeKey === "customer_statement", isEtims = d.typeKey === "etims_invoice", isVat = isEtims || d.typeKey === "credit_note" || d.typeKey === "debit_note";
  if (isStatement) {
    let bal = 0;
    const rows = d.lines.map((l) => {
      const debit = l.note === "debit", amt = l.quantity * l.unitPrice;
      bal += debit ? amt : -amt;
      const fmt = (n: number) => money(n, d.currency).replace(`${d.currency} `, "");
      return [l.description, debit ? fmt(amt) : "", debit ? "" : fmt(amt), fmt(bal)];
    });
    const cw = [doc.width - 3 * 86, 86, 86, 86];
    doc.table(["Date and entry", "Debit", "Credit", "Balance"], rows, cw, ["l", "r", "r", "r"], 9, [24, 40, 60]);
    doc.gap(8); doc.ensure(30);
    doc.rect(R - 220, doc.y - 20, 220, 22, BLACK); doc.text(R - 212, doc.y - 14, "BALANCE DUE", 9, true, GOLD);
    doc.text(R - 8, doc.y - 14, money(Number(d.data.closing_balance ?? 0), d.currency), 10.5, true, WHITE, "r"); doc.y -= 28;
  } else if (d.hasLines && d.lines.length) {
    const showAcc = d.typeKey === "inspection_report", showSched = d.typeKey === "delivery_schedule";
    const head = ["No.", "Description", "Unit", "Qty", ...(showAcc ? ["Accepted"] : []), ...(showSched ? ["Deliver by", "Delivered"] : []), ...(d.hasPrices ? ["Unit price", "Amount"] : [])];
    const fixed = [26, 44, 52, ...(showAcc ? [58] : []), ...(showSched ? [70, 60] : []), ...(d.hasPrices ? [74, 84] : [])];
    const cols = [fixed[0], doc.width - fixed.reduce((a, b) => a + b, 0), ...fixed.slice(1)];
    const align: ("l" | "r")[] = ["l", "l", "l", "r", ...(showAcc ? (["r"] as const) : []), ...(showSched ? (["l", "r"] as const) : []), ...(d.hasPrices ? (["r", "r"] as const) : [])];
    doc.table(head, d.lines.map((l, i) => [String(i + 1), l.description, l.unit ?? "", qtyFmt(l.quantity), ...(showAcc ? [l.accepted == null ? "-" : qtyFmt(l.accepted)] : []), ...(showSched ? [l.deliveryDate ?? "-", qtyFmt(l.delivered ?? 0)] : []),
      ...(d.hasPrices ? [money(l.unitPrice, d.currency).replace(`${d.currency} `, ""), money(l.quantity * l.unitPrice, d.currency).replace(`${d.currency} `, "")] : [])]), cols, align, 9, [24, 40, 60]);
  }
  if (isVat) {
    const net = d.lines.reduce((a, l) => a + l.quantity * l.unitPrice, 0), vat = d.total - net, rate = d.data.vat_rate || "16";
    doc.gap(8); doc.ensure(100);
    const bx = R - 220, y0 = doc.y;
    doc.text(bx, y0 - 10, "Subtotal (excl. VAT)", 9, false, GREY); doc.text(R, y0 - 10, money(net, d.currency), 9.5, true, [38, 50, 56], "r");
    doc.text(bx, y0 - 24, `VAT ${rate}%`, 9, false, GREY); doc.text(R, y0 - 24, money(vat, d.currency), 9.5, true, [38, 50, 56], "r");
    doc.rect(bx, y0 - 52, 220, 22, BLACK); doc.text(bx + 8, y0 - 46, "TOTAL (incl. VAT)", 9, true, GOLD); doc.text(R - 8, y0 - 46, money(d.total, d.currency), 10.5, true, WHITE, "r");
    // QR area: the QR code / verification link from eTIMS is entered by hand and printed here
    let qy = y0 - 24;
    if (isEtims) {
      doc.text(L, y0 - 10 + 0, "KRA eTIMS verification", 8, true, BLUE);
      for (const ln of wrap(d.data.qr_payload || "(QR / verification link not entered)", 150, 8)) { doc.text(L, qy, ln, 8, false, GREY); qy -= 10; }
    }
    doc.y = Math.min(y0 - 62, qy) - 8;
  } else if (d.hasPrices && !isStatement) { doc.gap(8); doc.ensure(30); doc.rect(R - 200, doc.y - 20, 200, 22, BLACK); doc.text(R - 192, doc.y - 14, "TOTAL", 9, true, GOLD); doc.text(R - 8, doc.y - 14, money(d.total, d.currency), 10.5, true, WHITE, "r"); doc.y -= 28; }
  if (d.notes) { doc.gap(6); doc.para("Notes", 8, true, BLUE); doc.para(d.notes, 9.5); }

  doc.gap(14); doc.ensure(130);
  doc.text(L, doc.y - 4, "SIGNATURES", 8.5, true, BLUE); doc.y -= 10; doc.rule(doc.y, GOLD);
  const roles = d.signatures.length ? d.signatures : [];
  let y = doc.y - 8;
  for (const s of roles) { y -= 14; doc.text(L, y, `${s.role}:`, 9, true); doc.text(L + 110, y, `${s.name}   (signed electronically ${s.at})`, 9); }
  const half = doc.width / 2 - 12, rx = L + doc.width / 2 + 12;
  y -= 30; doc.hline(L, L + half, y); doc.hline(rx, R, y);
  doc.text(L, y - 11, "Prepared / issued by (signature, date)", 8, false, GREY); doc.text(rx, y - 11, "Authorised / received by (signature, date)", 8, false, GREY);
  doc.y = y - 24;
  return doc.build();
}

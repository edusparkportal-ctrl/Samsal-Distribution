import { Badge } from "@/components/admin/ui";
import { APPROVAL_LABEL, APPROVAL_TONE, DOC_LABEL, DOC_TONE, PAY_LABEL, PAY_TONE } from "@/lib/expenses";

/** The three statuses are separate: approval of the transaction, verification of the document, and payment. */
export function StatusBadges({ approval, doc, payment }: { approval: string; doc: string; payment: string }) {
  return (
    <span className="inline-flex flex-wrap gap-1.5">
      <Badge tone={APPROVAL_TONE[approval] ?? "grey"}>Approval: {APPROVAL_LABEL[approval] ?? approval}</Badge>
      <Badge tone={DOC_TONE[doc] ?? "grey"}>Document: {DOC_LABEL[doc] ?? doc}</Badge>
      <Badge tone={PAY_TONE[payment] ?? "grey"}>{PAY_LABEL[payment] ?? payment}</Badge>
    </span>
  );
}

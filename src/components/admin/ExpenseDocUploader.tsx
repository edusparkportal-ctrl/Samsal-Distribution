"use client";

import { useRef, useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { createSupabaseBrowserClient } from "@/lib/supabase/client";
import { buildStoragePath, extensionOf } from "@/lib/media";
import { PDF_MAX_BYTES, PDF_MIN_BYTES } from "@/lib/expenses";
import { registerExpenseDocument } from "@/app/admin/(panel)/expenses/actions";

/**
 * Browser -> private "expense-docs" bucket, then the server reads the real bytes back, confirms it is a PDF, fingerprints it and
 * records a new version. A stored file can never be overwritten or deleted, so a replacement is always a new version with a reason.
 */
export function ExpenseDocUploader({ expenseId, nextVersion }: { expenseId: string; nextVersion: number }) {
  const router = useRouter();
  const ref = useRef<HTMLFormElement>(null);
  const [pending, start] = useTransition();
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  const replacing = nextVersion > 1;

  function submit(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const fd = new FormData(e.currentTarget);
    const file = fd.get("file");
    if (!(file instanceof File) || !file.size) return setMsg({ ok: false, text: "Choose the PDF first." });
    if (extensionOf(file.name) !== "pdf") return setMsg({ ok: false, text: "Only PDF files are accepted. Scan the signed and stamped document and save it as a PDF." });
    if (file.size < PDF_MIN_BYTES || file.size > PDF_MAX_BYTES) return setMsg({ ok: false, text: "The PDF must be between 1 KB and 15 MB." });
    if (fd.get("attested") !== "on") return setMsg({ ok: false, text: "Tick the box to confirm the PDF is clear, scanned, signed and stamped." });
    const note = String(fd.get("note") || "").trim();
    if (replacing && note.length < 10) return setMsg({ ok: false, text: "Say why you are replacing the document (at least 10 characters)." });
    setMsg(null);
    start(async () => {
      try {
        const head = new TextDecoder().decode(await file.slice(0, 5).arrayBuffer());
        if (head !== "%PDF-") return setMsg({ ok: false, text: "That file is not a real PDF." });
        const path = buildStoragePath("expense", file.name, crypto.randomUUID());
        const up = await createSupabaseBrowserClient().storage.from("expense-docs").upload(path, file, { upsert: false, contentType: "application/pdf" });
        if (up.error) return setMsg({ ok: false, text: "Upload failed. You may not have permission, or the file is too large." });
        const res = await registerExpenseDocument({ expenseId, path, originalName: file.name, attested: true, note });
        setMsg(res.ok ? { ok: true, text: res.message } : { ok: false, text: res.error });
        if (res.ok) { ref.current?.reset(); router.refresh(); }
      } catch {
        setMsg({ ok: false, text: "Upload failed. Check your connection and try again." });
      }
    });
  }

  return (
    <form ref={ref} onSubmit={submit} className="space-y-3">
      <div>
        <label htmlFor="exp-file" className="field-label">{replacing ? `Upload version ${nextVersion} (PDF)` : "Signed and stamped PDF"}</label>
        <input id="exp-file" name="file" type="file" accept="application/pdf,.pdf" required className="field-input" />
      </div>
      {replacing && (
        <div>
          <label htmlFor="exp-note" className="field-label">Why is the document being replaced?</label>
          <input id="exp-note" name="note" maxLength={500} minLength={10} className="field-input" placeholder="e.g. Rescanned: the stamp was cut off" />
        </div>
      )}
      <label className="flex items-start gap-2 text-sm text-charcoal">
        <input type="checkbox" name="attested" className="mt-1" />
        <span>I confirm this PDF is a clear, scanned copy that is signed and stamped, and that it supports this transaction.</span>
      </label>
      <p className="text-xs text-grey-500">PDF only, up to 15 MB. Files are stored privately. Earlier versions are always kept; nothing is overwritten or deleted.</p>
      {msg && <p role={msg.ok ? "status" : "alert"} className={`rounded-md border px-3 py-2 text-sm ${msg.ok ? "border-green-200 bg-green-50 text-green-900" : "border-red-200 bg-red-50 text-red-800"}`}>{msg.text}</p>}
      <button disabled={pending} className="btn-primary px-4 py-2 text-sm disabled:opacity-60">{pending ? "Uploading…" : replacing ? "Upload new version" : "Upload PDF"}</button>
    </form>
  );
}

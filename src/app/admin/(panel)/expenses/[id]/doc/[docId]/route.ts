import { NextResponse } from "next/server";
import { needsMfaMessage } from "@/lib/security/mfa";
import { requireStaff } from "@/lib/auth/session";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { isUuid } from "@/lib/admin/forms";

export const dynamic = "force-dynamic";

/**
 * Secure preview / download of a supporting PDF. The database function checks that this person may see the expense and writes the
 * event to the audit trail; the file link then lasts 60 seconds. The bucket is private and has no public URL.
 */
export async function GET(req: Request, { params }: { params: Promise<{ id: string; docId: string }> }) {
  await requireStaff();
  const { id, docId } = await params;
  if (!isUuid(id) || !isUuid(docId)) return new NextResponse("Not found", { status: 404 });
  const download = new URL(req.url).searchParams.get("dl") === "1";
  const sb = await createSupabaseServerClient();
  const { data, error } = await sb.rpc("exp_doc_open", { p_doc: docId, p_download: download });
  if (needsMfaMessage(error?.message)) return NextResponse.redirect(new URL(`/admin/mfa/verify?next=${encodeURIComponent(new URL(req.url).pathname)}&fresh=1`, req.url), { status: 303, headers: { "Cache-Control": "no-store" } });
  const row = Array.isArray(data) ? data[0] : data;
  if (error || !row?.storage_path) return new NextResponse("Not found", { status: 404 });
  const { data: signed, error: sErr } = await sb.storage.from("expense-docs").createSignedUrl(row.storage_path, 60, download ? { download: row.file_name } : undefined);
  if (sErr || !signed?.signedUrl) return new NextResponse("The file could not be opened.", { status: 404 });
  return NextResponse.redirect(signed.signedUrl, { status: 302, headers: { "Cache-Control": "no-store", "Referrer-Policy": "no-referrer" } });
}

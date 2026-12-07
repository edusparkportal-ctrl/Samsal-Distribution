import { NextResponse } from "next/server";
import { appIcon } from "@/lib/brand-logo";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

const NAME = /^(admin|portal)-(maskable-)?(192|512)\.png$/;

/** App icons built from the uploaded company logo. Public, allow-listed file names only, no other input. */
export async function GET(_req: Request, { params }: { params: Promise<{ name: string }> }) {
  const m = NAME.exec((await params).name);
  if (!m) return new NextResponse("Not found", { status: 404 });
  const body = await appIcon(Number(m[3]), Boolean(m[2]), m[1] === "admin");
  return new NextResponse(new Uint8Array(body), {
    headers: { "Content-Type": "image/png", "Cache-Control": "public, max-age=3600, s-maxage=3600, stale-while-revalidate=86400", "X-Content-Type-Options": "nosniff" },
  });
}

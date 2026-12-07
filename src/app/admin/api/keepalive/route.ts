import { NextResponse } from "next/server";
import { getSession } from "@/lib/auth/session";

export const dynamic = "force-dynamic";

/** Sent by the browser only while the person is actually using the admin area. The middleware refreshes the activity clock on this request. */
export async function POST() {
  const s = await getSession();
  return new NextResponse(null, { status: s.status === "ok" ? 204 : 401, headers: { "Cache-Control": "no-store" } });
}

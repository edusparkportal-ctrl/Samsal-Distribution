import { NextResponse, type NextRequest } from "next/server";
import { updateSession } from "@/lib/supabase/middleware";
import { IDLE_COOKIE, IDLE_GRACE_MS, IDLE_MS } from "@/lib/security/idle";
import { buildCsp, cspHeaderName, newNonce } from "@/lib/security/csp.mjs";

/**
 * Gatekeeper for /admin and /portal. This is a FIRST line of defence only (it redirects anonymous visitors);
 * every admin page and server action re-checks the user's permissions on the server, and the
 * database enforces them again with Row Level Security (including multi-factor assurance).
 *
 * It also issues the per-request Content-Security-Policy nonce for the admin area, so no inline script
 * is trusted there. (Set CSP_REPORT_ONLY=1 in Vercel to observe violations without blocking.)
 */
const PUBLIC_ADMIN_PATHS = ["/admin/login", "/admin/forgot-password"];
// The customer portal is a separate area with its own sign-in. Customers never use /admin.
const PUBLIC_PORTAL_PATHS = ["/portal/login", "/portal/register", "/portal/forgot-password", "/portal/install"];

export async function middleware(request: NextRequest) {
  const { pathname } = request.nextUrl;
  const dev = process.env.NODE_ENV !== "production";
  const reportOnly = process.env.CSP_REPORT_ONLY === "1";

  const nonce = newNonce();
  const csp = buildCsp({ nonce, dev, supabaseUrl: process.env.NEXT_PUBLIC_SUPABASE_URL, reportUri: "/api/csp-report" });
  const requestHeaders = new Headers(request.headers);
  requestHeaders.set("x-nonce", nonce);
  requestHeaders.set("x-pathname", pathname);
  requestHeaders.set("content-security-policy", csp); // Next.js reads the nonce from here

  const { response, user, configured, endSession } = await updateSession(request, requestHeaders);

  response.headers.set(cspHeaderName(reportOnly), csp);
  // Never let search engines or caches keep admin or portal pages.
  response.headers.set("X-Robots-Tag", "noindex, nofollow");
  response.headers.set("Cache-Control", "private, no-store");

  const portal = pathname === "/portal" || pathname.startsWith("/portal/");
  const loginPath = portal ? "/portal/login" : "/admin/login";

  if (!configured) {
    // Supabase not set up yet: these areas simply are not available.
    if (pathname !== loginPath) return NextResponse.redirect(new URL(loginPath, request.url));
    return response;
  }

  const isPublic = portal ? PUBLIC_PORTAL_PATHS.includes(pathname) : PUBLIC_ADMIN_PATHS.includes(pathname);
  if (!user && !isPublic) {
    const url = new URL(loginPath, request.url);
    if (pathname !== "/admin" && pathname !== "/portal") url.searchParams.set("next", pathname);
    return NextResponse.redirect(url);
  }

  // Admin inactivity limit (server side): 5 minutes without a request that a person made. Background prefetches do not count.
  // The cookie holds "<last activity ms>.<sign-in time ms>"; a different sign-in time means a fresh login, which restarts the clock.
  if (user && !portal && !isPublic) {
    const now = Date.now();
    const stamp = String(user.last_sign_in_at ? Date.parse(user.last_sign_in_at) || 0 : 0);
    const raw = request.cookies.get(IDLE_COOKIE)?.value ?? "";
    const [tsText, signedIn] = raw.split(".");
    const ts = Number(tsText);
    if (raw && signedIn === stamp && Number.isFinite(ts) && now - ts > IDLE_MS + IDLE_GRACE_MS) {
      const ended = await endSession();
      const out = NextResponse.redirect(new URL("/admin/login?reason=idle", request.url));
      for (const c of ended.cookies.getAll()) out.cookies.set(c);
      out.cookies.set(IDLE_COOKIE, "", { path: "/admin", maxAge: 0 });
      out.headers.set("Cache-Control", "private, no-store");
      return out;
    }
    const prefetch = request.headers.has("next-router-prefetch") || request.headers.get("purpose") === "prefetch";
    if (!prefetch) {
      response.cookies.set(IDLE_COOKIE, `${now}.${stamp}`, { path: "/admin", httpOnly: true, sameSite: "lax", secure: process.env.NODE_ENV === "production", maxAge: 60 * 60 * 24 * 30 });
    }
  }
  return response;
}

export const config = {
  // Only the admin area and the customer portal; the public website never touches auth cookies (keeps pages cacheable).
  matcher: ["/admin/:path*", "/portal/:path*"],
};

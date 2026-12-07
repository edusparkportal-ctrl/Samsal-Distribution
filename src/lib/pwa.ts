/** Installable-app (PWA) definitions. Two apps share one service worker but have their own manifest, icons and scope. */
export type PwaApp = "admin" | "portal";

export const PWA: Record<PwaApp, { name: string; short: string; description: string; scope: string; start: string; manifest: string; themeColor: string }> = {
  admin: {
    name: "SAMSAL Admin",
    short: "SAMSAL Admin",
    description: "SAMSAL administration: operations, finance, HR, procurement and inventory for authorised staff.",
    scope: "/admin",
    start: "/admin",
    manifest: "/pwa/admin.webmanifest",
    themeColor: "#142D4E",
  },
  portal: {
    name: "SAMSAL Customer Portal",
    short: "SAMSAL Portal",
    description: "Order, track deliveries, view invoices and manage your SAMSAL wholesale account.",
    scope: "/portal",
    start: "/portal",
    manifest: "/pwa/portal.webmanifest",
    themeColor: "#142D4E",
  },
};

export function manifestFor(app: PwaApp) {
  const c = PWA[app];
  return {
    id: c.start,
    name: c.name,
    short_name: c.short,
    description: c.description,
    start_url: c.start,
    scope: c.scope,
    display: "standalone",
    orientation: "any",
    background_color: "#FFFFFF",
    theme_color: c.themeColor,
    lang: "en-KE",
    categories: ["business", "productivity"],
    icons: [
      { src: `/pwa/icon/${app}-192.png`, sizes: "192x192", type: "image/png", purpose: "any" },
      { src: `/pwa/icon/${app}-512.png`, sizes: "512x512", type: "image/png", purpose: "any" },
      { src: `/pwa/icon/${app}-maskable-512.png`, sizes: "512x512", type: "image/png", purpose: "maskable" },
    ],
    shortcuts:
      app === "admin"
        ? [{ name: "Approvals", url: "/admin/approvals" }, { name: "Expenses", url: "/admin/expenses" }]
        : [{ name: "Catalogue", url: "/portal/catalogue" }, { name: "Orders", url: "/portal/orders" }],
  };
}

export function manifestResponse(app: PwaApp) {
  return new Response(JSON.stringify(manifestFor(app)), {
    headers: { "Content-Type": "application/manifest+json; charset=utf-8", "Cache-Control": "public, max-age=3600" },
  });
}

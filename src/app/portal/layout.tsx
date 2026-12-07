import type { Metadata } from "next";
import type { ReactNode } from "react";
import PwaRegister from "@/components/PwaRegister";
import { PWA } from "@/lib/pwa";

export const metadata: Metadata = {
  robots: { index: false, follow: false },
  title: { default: "Customer portal", template: "%s | SAMSAL portal" },
  manifest: PWA.portal.manifest,
  appleWebApp: { capable: true, title: PWA.portal.short, statusBarStyle: "black-translucent" },
  icons: { apple: "/pwa/icon/portal-192.png" },
};

export default function PortalLayout({ children }: { children: ReactNode }) {
  return <><PwaRegister scope="/portal" />{children}</>;
}

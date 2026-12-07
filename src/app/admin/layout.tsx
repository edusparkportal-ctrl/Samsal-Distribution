import type { Metadata } from "next";
import type { ReactNode } from "react";
import PwaRegister from "@/components/PwaRegister";
import { PWA } from "@/lib/pwa";

export const metadata: Metadata = {
  manifest: PWA.admin.manifest,
  appleWebApp: { capable: true, title: PWA.admin.short, statusBarStyle: "black-translucent" },
  icons: { apple: "/pwa/icon/admin-192.png" },
};

export default function AdminLayout({ children }: { children: ReactNode }) {
  return <><PwaRegister scope="/admin" />{children}</>;
}

import type { Metadata } from "next";
import Link from "next/link";
import InstallApp from "@/components/InstallApp";
import { Logo } from "@/components/Logo";

export const metadata: Metadata = { title: "Get the customer app", robots: { index: false, follow: false } };

export default function Page() {
  return (
    <main className="flex min-h-screen items-center justify-center bg-navy px-4 py-12">
      <div className="w-full max-w-md">
        <div className="mb-8 flex justify-center"><Logo onDark /></div>
        <div className="rounded-lg bg-white p-6 shadow-xl sm:p-8">
          <h1 className="text-xl font-bold text-navy">Get the SAMSAL customer app</h1>
          <p className="mt-2 text-sm text-charcoal">Install the portal on your phone or computer for one-tap access to the catalogue, orders, invoices and delivery tracking. It opens like any other app, with no app store needed.</p>
          <InstallApp app="portal" className="mt-6" />
          <p className="mt-6 border-t border-grey-200 pt-5 text-sm text-charcoal">
            <Link href="/portal/login" className="font-semibold text-teal-dark underline underline-offset-2">Open the portal in your browser instead</Link>
          </p>
        </div>
        <p className="mt-6 text-center text-xs text-white/70"><Link href="/" className="underline underline-offset-2">Back to the website</Link></p>
      </div>
    </main>
  );
}

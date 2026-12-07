"use client";

import { useEffect, useState } from "react";
import { PWA, type PwaApp } from "@/lib/pwa";

type PromptEvent = Event & { prompt: () => Promise<void>; userChoice: Promise<{ outcome: "accepted" | "dismissed" }> };

/**
 * "Install the app" control. Uses the browser's own install prompt where it exists (Chrome, Edge, Android, desktop),
 * and shows plain step-by-step instructions where it does not (iPhone/iPad Safari, Firefox, Safari on Mac).
 */
export default function InstallApp({ app, variant = "button", className = "" }: { app: PwaApp; variant?: "button" | "link" | "compact"; className?: string }) {
  const cfg = PWA[app];
  const [evt, setEvt] = useState<PromptEvent | null>(null);
  const [installed, setInstalled] = useState(false);
  const [help, setHelp] = useState(false);
  const [platform, setPlatform] = useState<"ios" | "android" | "desktop">("desktop");

  useEffect(() => {
    const ua = navigator.userAgent;
    const ios = /iPad|iPhone|iPod/.test(ua) || (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1);
    setPlatform(ios ? "ios" : /Android/i.test(ua) ? "android" : "desktop");
    const standalone = window.matchMedia("(display-mode: standalone)").matches || (navigator as unknown as { standalone?: boolean }).standalone === true;
    if (standalone) setInstalled(true);
    const onPrompt = (e: Event) => { e.preventDefault(); setEvt(e as PromptEvent); };
    const onInstalled = () => { setInstalled(true); setEvt(null); };
    window.addEventListener("beforeinstallprompt", onPrompt);
    window.addEventListener("appinstalled", onInstalled);
    return () => { window.removeEventListener("beforeinstallprompt", onPrompt); window.removeEventListener("appinstalled", onInstalled); };
  }, []);

  if (installed) return variant === "link" || variant === "compact" ? null : <p role="status" className={`text-sm text-grey-500 ${className}`}>The {cfg.short} app is installed on this device.</p>;

  async function install() {
    if (evt) {
      await evt.prompt();
      const choice = await evt.userChoice.catch(() => null);
      if (choice?.outcome === "accepted") setInstalled(true);
      setEvt(null);
    } else setHelp((v) => !v);
  }

  const steps =
    platform === "ios"
      ? ["Open this page in Safari (not inside another app).", "Tap the Share button (the square with an arrow).", "Choose “Add to Home Screen”, then tap Add."]
      : platform === "android"
        ? ["Open this page in Chrome.", "Tap the menu (three dots) at the top right.", "Choose “Install app” (or “Add to Home screen”), then confirm."]
        : ["Use Chrome or Edge on your computer.", "Click the install icon at the right end of the address bar, or open the browser menu and choose “Install”.", "Confirm. The app then opens in its own window and appears in your Start menu or Applications."];

  const btn = (
    <button type="button" onClick={install} aria-expanded={!evt ? help : undefined} className={variant === "link" ? "underline underline-offset-2 hover:opacity-80" : "btn-primary min-h-[44px] px-5"}>
      {variant === "link" ? `Get the ${cfg.short} app` : `Install ${cfg.short}`}
    </button>
  );
  const helpBox = help && !evt && (
    <div role="region" aria-label="How to install" className="mt-3 rounded-md border border-grey-200 bg-white p-4 text-left text-sm text-charcoal">
      <p className="font-semibold text-navy">How to install on {platform === "ios" ? "iPhone or iPad" : platform === "android" ? "Android" : "your computer"}</p>
      <ol className="mt-2 list-decimal space-y-1 pl-5">{steps.map((s) => <li key={s}>{s}</li>)}</ol>
    </div>
  );

  if (variant === "compact")
    return (
      <div className={`relative ${className}`}>
        <button type="button" onClick={install} aria-expanded={!evt ? help : undefined} className="flex min-h-[36px] items-center gap-1.5 rounded border border-grey-300 px-3 py-1.5 text-sm font-medium text-navy hover:bg-grey">
          <span aria-hidden="true">⤓</span><span className="hidden sm:inline">Install app</span><span className="sr-only sm:hidden">Install app</span>
        </button>
        {help && !evt && <div className="absolute right-0 top-full z-30 mt-2 w-72">{helpBox}</div>}
      </div>
    );
  if (variant === "link") return <span className={className}>{btn}{help && !evt && <span className="mt-2 block text-left text-xs font-normal opacity-90">{steps.map((s, i) => <span key={s} className="block">{i + 1}. {s}</span>)}</span>}</span>;
  return <div className={className}>{btn}{helpBox}</div>;
}

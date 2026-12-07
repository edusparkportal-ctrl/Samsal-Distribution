"use client";

import { useEffect } from "react";

/** Registers the shared service worker for one app scope (/admin or /portal). Failure is harmless: the site just stays a normal website. */
export default function PwaRegister({ scope }: { scope: string }) {
  useEffect(() => {
    if (!("serviceWorker" in navigator)) return;
    navigator.serviceWorker.register("/sw.js", { scope }).catch(() => {});
  }, [scope]);
  return null;
}

"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { idleSignOut } from "@/app/admin/login/actions";
import { IDLE_MS, IDLE_STORAGE_KEY, IDLE_WARN_MS } from "@/lib/security/idle";

const EVENTS = ["pointerdown", "pointermove", "keydown", "scroll", "touchstart", "wheel"] as const;

/**
 * Signs the admin out after 5 minutes without activity, with a 60-second warning. Activity is shared between tabs
 * (so a busy tab keeps a quiet one alive) and reported to the server about twice a minute, so long forms do not time out while being filled in.
 */
export default function IdleGuard() {
  const last = useRef(Date.now());
  const sentAt = useRef(Date.now());
  const ending = useRef(false);
  const [left, setLeft] = useState<number | null>(null);

  const mark = useCallback(() => {
    const now = Date.now();
    last.current = now;
    try { localStorage.setItem(IDLE_STORAGE_KEY, String(now)); } catch { /* storage unavailable: this tab still tracks itself */ }
  }, []);

  useEffect(() => {
    mark();
    let throttle = 0;
    const onActivity = () => {
      const now = Date.now();
      if (now - throttle < 2000) return;
      throttle = now;
      if (!ending.current) mark();
      setLeft(null);
    };
    for (const e of EVENTS) window.addEventListener(e, onActivity, { passive: true });

    const tick = () => {
      if (ending.current) return;
      let seen = last.current;
      try { seen = Math.max(seen, Number(localStorage.getItem(IDLE_STORAGE_KEY)) || 0); } catch { /* ignore */ }
      const idle = Date.now() - seen;
      if (idle >= IDLE_MS) {
        ending.current = true;
        setLeft(0);
        idleSignOut().catch(() => { window.location.href = "/admin/login?reason=idle"; });
        return;
      }
      setLeft(idle >= IDLE_MS - IDLE_WARN_MS ? Math.ceil((IDLE_MS - idle) / 1000) : null);
      // Tell the server we are still here (only when there was activity since the last report).
      if (seen > sentAt.current && Date.now() - sentAt.current > 30_000) {
        sentAt.current = Date.now();
        fetch("/admin/api/keepalive", { method: "POST", credentials: "same-origin" }).catch(() => {});
      }
    };
    const timer = window.setInterval(tick, 1000);
    const onVisible = () => { if (document.visibilityState === "visible") tick(); };
    document.addEventListener("visibilitychange", onVisible);
    return () => {
      for (const e of EVENTS) window.removeEventListener(e, onActivity);
      window.clearInterval(timer);
      document.removeEventListener("visibilitychange", onVisible);
    };
  }, [mark]);

  if (left === null) return null;
  return (
    <div role="alertdialog" aria-modal="true" aria-labelledby="idle-title" className="fixed inset-0 z-[70] flex items-center justify-center bg-black/60 px-4">
      <div className="w-full max-w-sm rounded-lg bg-white p-6 text-center shadow-xl">
        <h2 id="idle-title" className="text-lg font-bold text-navy">Still there?</h2>
        <p className="mt-2 text-sm text-charcoal">For security you will be signed out in <strong>{left}</strong> second{left === 1 ? "" : "s"} because there has been no activity.</p>
        <button type="button" onClick={() => { mark(); setLeft(null); }} className="btn-primary mt-5 min-h-[44px] w-full">Stay signed in</button>
      </div>
    </div>
  );
}

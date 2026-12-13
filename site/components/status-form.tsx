"use client";

import { useState } from "react";
import type { Result } from "@/lib/supabase";

export function useAction() {
  const [status, setStatus] = useState("");
  const [busy, setBusy] = useState(false);
  const [done, setDone] = useState(false);
  async function run(work: () => Promise<Result>, working: string) {
    setBusy(true);
    setStatus(working);
    const result = await work();
    setStatus(result.message);
    setDone(result.ok);
    setBusy(false);
  }
  return { status, setStatus, busy, done, run };
}

export function Status({ text }: { text: string }) {
  return (
    <p role="status" aria-live="polite" className="mt-5 min-h-[1.7em]">
      {text}
    </p>
  );
}

"use client";

import { useRef, useState } from "react";
import type { Result } from "@/lib/supabase";

export function useAction() {
  const [status, setStatus] = useState("");
  const [busy, setBusy] = useState(false);
  const [done, setDone] = useState(false);
  const running = useRef(false);

  async function run<T extends Result>(work: () => Promise<T>, working: string): Promise<T | undefined> {
    if (running.current) return undefined;
    running.current = true;
    setBusy(true);
    setStatus(working);
    try {
      const result = await work();
      setStatus(result.message);
      setDone(result.ok);
      return result;
    } catch {
      setStatus("Something went wrong. Please try again.");
      return undefined;
    } finally {
      running.current = false;
      setBusy(false);
    }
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

"use client";

import { createContext, useContext, useEffect, useState, useSyncExternalStore } from "react";
import { createDemoApp, type DemoApp, type DemoState } from "@/lib/demo-app";

const DemoAppContext = createContext<DemoApp | null>(null);

export function DemoAppProvider({ children }: { children: React.ReactNode }) {
  const [app] = useState(() => createDemoApp());
  return <DemoAppContext value={app}>{children}</DemoAppContext>;
}

export function useDemoApp(): DemoApp {
  const app = useContext(DemoAppContext);
  if (!app) throw new Error("useDemoApp needs a DemoAppProvider");
  return app;
}

export function useDemoState(): DemoState {
  const app = useDemoApp();
  return useSyncExternalStore(app.subscribe, app.get, app.getInitial);
}

/** When the session ends by the visitor's own clock. Null on the server and between sessions. */
export function useSessionEnd(): Date | null {
  const app = useDemoApp();
  const { session } = useDemoState();
  const [end, setEnd] = useState<Date | null>(null);
  useEffect(() => {
    setEnd(session && new Date(Date.now() + app.read().left * 1000));
  }, [app, session]);
  return end;
}

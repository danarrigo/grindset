"use client";

import { useEffect, useRef, useState } from "react";
import { confirmationState, recoveryRedirect, type Confirmation } from "@/lib/confirmation";

const initial: Confirmation = {
  title: "Return to Grindset",
  message: "Open the confirmation link from your email, then return to Grindset Settings and sign in. This page does not sign you in automatically.",
};

export function ConfirmationStatus() {
  const [state, setState] = useState(initial);
  const handled = useRef(false);

  useEffect(() => {
    if (handled.current) return;
    handled.current = true;
    const redirect = recoveryRedirect(window.location.hash);
    if (redirect) {
      window.location.replace(redirect);
      return;
    }
    const next = confirmationState(window.location.search, window.location.hash);
    window.history.replaceState(null, "", window.location.pathname);
    setState(next);
  }, []);

  return (
    <div role="status">
      <h2 className="!mt-0">{state.title}</h2>
      <p>{state.message}</p>
    </div>
  );
}

"use client";

import { useEffect, useState, type FormEvent } from "react";
import { Status, useAction } from "@/components/status-form";
import { recoveryToken, requestReset, setPassword } from "@/lib/reset";

export function ResetForm() {
  const [token, setToken] = useState<string | null>(null);
  const { status, setStatus, busy, done, run } = useAction();

  useEffect(() => {
    setToken(recoveryToken(window.location.hash));
    // Remove the one-time sign-in from the address bar and history at once.
    window.history.replaceState(null, "", window.location.pathname);
  }, []);

  function request(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const email = String(new FormData(event.currentTarget).get("email")).trim();
    run(() => requestReset(globalThis.fetch.bind(globalThis), email), "Sending…");
  }

  function change(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    const password = String(data.get("password"));
    if (password !== String(data.get("confirm"))) {
      setStatus("The two passwords don’t match.");
      return;
    }
    run(() => setPassword(globalThis.fetch.bind(globalThis), token!, password), "Saving…");
  }

  return (
    <>
      {!done && !token && (
        <form onSubmit={request} className="grid gap-5">
          <p>Enter your account’s email. We’ll send a link to choose a new password.</p>
          <div className="field">
            <label htmlFor="email">Email</label>
            <input id="email" name="email" type="email" autoComplete="username" required />
          </div>
          <button className="btn justify-self-start" type="submit" disabled={busy}>Send reset link</button>
        </form>
      )}
      {!done && token && (
        <form onSubmit={change} className="grid gap-5">
          <p>Choose a new password for your Grindset account.</p>
          <div className="field">
            <label htmlFor="password">New password</label>
            <input id="password" name="password" type="password" autoComplete="new-password" minLength={6} required />
          </div>
          <div className="field">
            <label htmlFor="confirm">Repeat new password</label>
            <input id="confirm" name="confirm" type="password" autoComplete="new-password" minLength={6} required />
          </div>
          <button className="btn justify-self-start" type="submit" disabled={busy}>Save new password</button>
        </form>
      )}
      <Status text={status} />
    </>
  );
}

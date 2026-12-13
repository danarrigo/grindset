"use client";

import type { FormEvent } from "react";
import { Status, useAction } from "@/components/status-form";
import { deleteAccount } from "@/lib/account";

export function DeleteForm() {
  const { status, busy, done, run } = useAction();

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = event.currentTarget;
    const data = new FormData(form);
    const email = String(data.get("email")).trim();
    const password = String(data.get("password"));
    form.password.value = "";
    run(() => deleteAccount(globalThis.fetch.bind(globalThis), email, password), "Deleting…");
  }

  return (
    <>
      {!done && (
        <form onSubmit={submit} className="mt-8 grid gap-5">
          <div className="field">
            <label htmlFor="email">Email</label>
            <input id="email" name="email" type="email" autoComplete="username" required />
          </div>
          <div className="field">
            <label htmlFor="password">Password</label>
            <input id="password" name="password" type="password" autoComplete="current-password" required />
          </div>
          <button className="btn danger justify-self-start" type="submit" disabled={busy}>Delete my account</button>
        </form>
      )}
      <Status text={status} />
    </>
  );
}

import { endSession, errorText, project, publicKey, type Fetch, type Result } from "./supabase";

export const resetPage = "https://grindset.now/reset-password/";

export type SetPasswordResult = Result & { expired?: boolean };

export function recoveryToken(hash: string): string | null {
  const params = new URLSearchParams(hash.replace(/^#/, ""));
  return params.get("type") === "recovery" ? params.get("access_token") : null;
}

export function callbackError(search: string, hash: string): string | null {
  const params = [new URLSearchParams(search), new URLSearchParams(hash.replace(/^#/, ""))];
  const has = (name: string) => params.some((p) => p.has(name));
  if (has("error") || has("error_code") || has("error_description")) {
    return "This reset link has expired or was already used. Request a new one below.";
  }
  return null;
}

export async function requestReset(fetch: Fetch, email: string): Promise<Result> {
  try {
    const response = await fetch(`${project}/auth/v1/recover?redirect_to=${encodeURIComponent(resetPage)}`, {
      method: "POST",
      headers: { apikey: publicKey, "Content-Type": "application/json" },
      body: JSON.stringify({ email }),
    });
    if (response.status === 429) {
      // "You can only request this after 52 seconds": the last link is on its
      // way, and only an account that exists gets this answer.
      const waiting = /after \d+ second/i.test(errorText(await response.json().catch(() => ({}))));
      if (!waiting) {
        return { ok: false, message: "Too many emails were sent just now. Wait an hour, then try again." };
      }
    } else if (!response.ok) {
      return { ok: false, message: "Could not send the email. Check the address and try again." };
    }
  } catch {
    return { ok: false, message: "Could not reach Grindset's server. Check your connection and try again." };
  }
  // The same answer whether or not the account exists, so this page cannot
  // reveal who has one.
  return { ok: true, message: "If that email has a Grindset account, a reset link is on its way. Open it on this device." };
}

export async function setPassword(fetch: Fetch, token: string, password: string): Promise<SetPasswordResult> {
  if (password.length < 8) return { ok: false, message: "Use at least 8 characters." };
  // The server counts bytes.
  if (new TextEncoder().encode(password).length > 72) return { ok: false, message: "That password is too long. Use up to 72 characters." };
  try {
    const response = await fetch(`${project}/auth/v1/user`, {
      method: "PUT",
      headers: { apikey: publicKey, "Content-Type": "application/json", Authorization: `Bearer ${token}` },
      body: JSON.stringify({ password }),
    });
    if (response.ok) {
      // Whoever knew the old password is signed out too, and so is this link.
      await endSession(fetch, token, "global");
      return { ok: true, message: "Password changed. Open Grindset and sign in with your new password." };
    }
    if (response.status >= 500) {
      return { ok: false, message: "Grindset's server had a problem saving your password. Try again in a moment." };
    }
    if (response.status === 429) {
      return { ok: false, message: "Too many attempts just now. Wait a moment, then try again." };
    }
    const text = errorText(await response.json().catch(() => ({})));
    if (/weak|short|characters/i.test(text)) return { ok: false, message: "That password is too weak. Try a longer one." };
    if (/same|different/i.test(text)) return { ok: false, message: "Choose a password different from your old one." };
    if (response.status === 401 || response.status === 403) {
      return { ok: false, expired: true, message: "This reset link has expired or was already used. Request a new one below." };
    }
    return { ok: false, message: "Could not save that password. Try a different one or request a new reset link." };
  } catch {
    return { ok: false, message: "Could not reach Grindset's server. Check your connection and try again." };
  }
}

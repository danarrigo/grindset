import { errorText, project, publicKey, type Fetch, type Result } from "./supabase";

export const resetPage = "https://grindset.now/reset-password/";

export function recoveryToken(hash: string): string | null {
  const params = new URLSearchParams(hash.replace(/^#/, ""));
  return params.get("type") === "recovery" ? params.get("access_token") : null;
}

export async function requestReset(fetch: Fetch, email: string): Promise<Result> {
  try {
    const response = await fetch(`${project}/auth/v1/recover?redirect_to=${encodeURIComponent(resetPage)}`, {
      method: "POST",
      headers: { apikey: publicKey, "Content-Type": "application/json" },
      body: JSON.stringify({ email }),
    });
    if (response.status === 429) {
      return { ok: false, message: "Too many emails were sent just now. Wait an hour, then try again." };
    }
    if (!response.ok) return { ok: false, message: "Could not send the email. Check the address and try again." };
  } catch {
    return { ok: false, message: "Could not reach Grindset's server. Check your connection and try again." };
  }
  // The same answer whether or not the account exists, so this page cannot
  // reveal who has one.
  return { ok: true, message: "If that email has a Grindset account, a reset link is on its way. Open it on this device." };
}

export async function setPassword(fetch: Fetch, token: string, password: string): Promise<Result> {
  if (password.length < 6) return { ok: false, message: "Use at least 6 characters." };
  try {
    const response = await fetch(`${project}/auth/v1/user`, {
      method: "PUT",
      headers: { apikey: publicKey, "Content-Type": "application/json", Authorization: `Bearer ${token}` },
      body: JSON.stringify({ password }),
    });
    if (response.ok) return { ok: true, message: "Password changed. Open Grindset and sign in with your new password." };
    const text = errorText(await response.json().catch(() => ({})));
    if (/weak|short|characters/i.test(text)) return { ok: false, message: "That password is too weak. Try a longer one." };
    if (/same|different/i.test(text)) return { ok: false, message: "Choose a password different from your old one." };
    return { ok: false, message: "This reset link has expired or was already used. Request a new one below." };
  } catch {
    return { ok: false, message: "Could not reach Grindset's server. Check your connection and try again." };
  }
}

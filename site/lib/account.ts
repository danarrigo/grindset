import { errorText, project, publicKey, type Fetch, type Result } from "./supabase";

async function bestEffortLogout(fetch: Fetch, headers: Record<string, string>, token: string) {
  try {
    await fetch(`${project}/auth/v1/logout`, {
      method: "POST",
      headers: { ...headers, Authorization: `Bearer ${token}` },
    });
  } catch {}
}

export async function deleteAccount(fetch: Fetch, email: string, password: string): Promise<Result> {
  const headers = { apikey: publicKey, "Content-Type": "application/json" };
  let response;
  try {
    response = await fetch(`${project}/auth/v1/token?grant_type=password`, {
      method: "POST",
      headers,
      body: JSON.stringify({ email, password }),
    });
  } catch {
    return { ok: false, message: "Could not reach Grindset's server. Check your connection and try again." };
  }
  if (!response.ok) {
    if (response.status === 429) {
      return { ok: false, message: "Too many sign-in attempts just now. Wait a moment, then try again. Nothing was deleted." };
    }
    if (response.status >= 500) {
      return { ok: false, message: "Grindset's server had a problem signing you in. Nothing was deleted. Try again later." };
    }
    const body = await response.json().catch(() => ({}));
    return {
      ok: false,
      message: /not confirmed/i.test(errorText(body))
        ? "This email was never confirmed, so there is no synced data. Confirm it first if you still want the account removed."
        : "That email and password did not match an account. Nothing was deleted.",
    };
  }
  let token: unknown;
  try {
    ({ access_token: token } = await response.json());
  } catch {
    return { ok: false, message: "Unexpected response from Grindset's server. Nothing was deleted. Try again later." };
  }
  if (typeof token !== "string" || token.length === 0) {
    return { ok: false, message: "Unexpected response from Grindset's server. Nothing was deleted. Try again later." };
  }
  try {
    response = await fetch(`${project}/rest/v1/rpc/delete_account`, {
      method: "POST",
      headers: { ...headers, Authorization: `Bearer ${token}` },
      body: "{}",
    });
  } catch {
    await bestEffortLogout(fetch, headers, token);
    return {
      ok: false,
      message: "The connection dropped before the server answered, so your account may already be deleted. Try again: if your email and password no longer match an account, it is gone.",
    };
  }
  if (!response.ok) {
    await bestEffortLogout(fetch, headers, token);
    return { ok: false, message: "The server could not delete the account. Nothing was deleted. Try again later." };
  }
  return {
    ok: true,
    message: "Your account and all of its synced data are deleted. Devices keep what is stored on them until you reset them in Grindset Settings.",
  };
}

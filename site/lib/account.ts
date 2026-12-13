import { errorText, project, publicKey, type Fetch, type Result } from "./supabase";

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
    const body = await response.json().catch(() => ({}));
    return {
      ok: false,
      message: /not confirmed/i.test(errorText(body))
        ? "This email was never confirmed, so there is no synced data. Confirm it first if you still want the account removed."
        : "That email and password did not match an account. Nothing was deleted.",
    };
  }
  const { access_token: token } = await response.json();
  try {
    response = await fetch(`${project}/rest/v1/rpc/delete_account`, {
      method: "POST",
      headers: { ...headers, Authorization: `Bearer ${token}` },
      body: "{}",
    });
  } catch {
    return { ok: false, message: "Could not reach Grindset's server. Nothing was deleted. Try again." };
  }
  if (!response.ok) {
    return { ok: false, message: "The server could not delete the account. Nothing was deleted. Try again later." };
  }
  return {
    ok: true,
    message: "Your account and all of its synced data are deleted. Devices keep what is stored on them until you reset them in Grindset Settings.",
  };
}

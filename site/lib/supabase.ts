export const project = "https://fajonmibrspfdozldjap.supabase.co";
// Public client key: the same one every app build ships with.
export const publicKey = "sb_publishable_vZzc9bEIG0f5im__x8A4RA_VAnCElrD";

export type Fetch = (url: string, init?: RequestInit) => Promise<Pick<Response, "ok" | "status" | "json">>;
export type Result = { ok: boolean; message: string };

/** Ends the sign-in of [token], or every sign-in of its account. Never fails or holds up the page. */
export async function endSession(fetch: Fetch, token: string, scope: "local" | "global"): Promise<void> {
  try {
    await fetch(`${project}/auth/v1/logout?scope=${scope}`, {
      method: "POST",
      headers: { apikey: publicKey, Authorization: `Bearer ${token}` },
      keepalive: true,
      signal: AbortSignal.timeout(5000),
    });
  } catch {}
}

type ErrorBody = { msg?: string; message?: string; error_description?: string };
export const errorText = (body: ErrorBody) => body.msg ?? body.error_description ?? body.message ?? "";

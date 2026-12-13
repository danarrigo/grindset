export const project = "https://fajonmibrspfdozldjap.supabase.co";
// Public client key: the same one every app build ships with.
export const publicKey = "sb_publishable_vZzc9bEIG0f5im__x8A4RA_VAnCElrD";

export type Fetch = (url: string, init?: RequestInit) => Promise<Pick<Response, "ok" | "status" | "json">>;
export type Result = { ok: boolean; message: string };

type ErrorBody = { msg?: string; message?: string; error_description?: string };
export const errorText = (body: ErrorBody) => body.msg ?? body.error_description ?? body.message ?? "";

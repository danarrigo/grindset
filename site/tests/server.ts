import type { Fetch } from "@/lib/supabase";

type Reply = { status: number; body?: unknown } | Error;

export function server(replies: Reply[]) {
  const calls: { url: string; options: RequestInit & { headers: Record<string, string> } }[] = [];
  const fetch: Fetch = async (url, options) => {
    calls.push({ url, options: options as RequestInit & { headers: Record<string, string> } });
    const reply = replies.shift()!;
    if (reply instanceof Error) throw reply;
    return { ok: reply.status < 300, status: reply.status, json: async () => reply.body ?? {} } as Response;
  };
  return { calls, fetch };
}

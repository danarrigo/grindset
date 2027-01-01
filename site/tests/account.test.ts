import { expect, test } from "vitest";
import { deleteAccount } from "@/lib/account";
import { project } from "@/lib/supabase";
import { server } from "./server";

test("signs in, then deletes with that session", async () => {
  const { calls, fetch } = server([{ status: 200, body: { access_token: "fixture-token" } }, { status: 204 }]);
  expect((await deleteAccount(fetch, "a@example.test", "pw")).ok).toBe(true);
  expect(calls[0].url).toBe(`${project}/auth/v1/token?grant_type=password`);
  expect(JSON.parse(String(calls[0].options.body))).toEqual({ email: "a@example.test", password: "pw" });
  expect(calls[1].url).toBe(`${project}/rest/v1/rpc/delete_account`);
  expect(calls[1].options.headers.Authorization).toBe("Bearer fixture-token");
});

test("a wrong password deletes nothing", async () => {
  const { calls, fetch } = server([{ status: 400, body: { error_description: "Invalid login credentials" } }]);
  const result = await deleteAccount(fetch, "a@example.test", "wrong");
  expect(result.ok).toBe(false);
  expect(result.message).toMatch(/did not match/);
  expect(calls).toHaveLength(1);
});

test("an unconfirmed email is explained", async () => {
  const { fetch } = server([{ status: 400, body: { msg: "Email not confirmed" } }]);
  expect((await deleteAccount(fetch, "a@example.test", "pw")).message).toMatch(/never confirmed/);
});

test("rate-limit and 5xx auth errors are distinguished from wrong credentials", async () => {
  const limited = await deleteAccount(server([{ status: 429 }]).fetch, "a@example.test", "pw");
  expect(limited.ok).toBe(false);
  expect(limited.message).toMatch(/Too many/);
  expect(limited.message).not.toMatch(/did not match/);

  const outage = await deleteAccount(server([{ status: 502 }]).fetch, "a@example.test", "pw");
  expect(outage.ok).toBe(false);
  expect(outage.message).toMatch(/server had a problem/);
  expect(outage.message).not.toMatch(/did not match/);
});

test("malformed or empty access_token fails cleanly without calling delete RPC", async () => {
  const badJsonFetch = async () => ({
    ok: true,
    status: 200,
    json: async () => {
      throw new SyntaxError("bad json");
    },
  });
  expect((await deleteAccount(badJsonFetch, "a@example.test", "pw")).message).toMatch(/Unexpected response/);

  const { calls, fetch } = server([{ status: 200, body: { access_token: "" } }]);
  const result = await deleteAccount(fetch, "a@example.test", "pw");
  expect(result.ok).toBe(false);
  expect(result.message).toMatch(/Unexpected response/);
  expect(calls).toHaveLength(1);
});

test("server and network failures on delete end only this sign-in and say what may have happened", async () => {
  const first = server([{ status: 200, body: { access_token: "t1" } }, { status: 500 }, { status: 204 }]);
  expect((await deleteAccount(first.fetch, "a", "b")).message).toMatch(/Nothing was deleted/);
  expect(first.calls).toHaveLength(3);
  expect(first.calls[2].url).toBe(`${project}/auth/v1/logout?scope=local`);
  expect(first.calls[2].options.headers.Authorization).toBe("Bearer t1");

  const second = server([{ status: 200, body: { access_token: "t2" } }, new TypeError("offline"), new TypeError("still offline")]);
  // The answer got lost, not necessarily the request.
  const dropped = await deleteAccount(second.fetch, "a", "b");
  expect(dropped.ok).toBe(false);
  expect(dropped.message).toMatch(/may already be deleted/);
  expect(dropped.message).not.toMatch(/Nothing was deleted/);
  expect(second.calls).toHaveLength(3);
  expect(second.calls[2].url).toBe(`${project}/auth/v1/logout?scope=local`);

  const third = server([new TypeError("offline")]);
  expect((await deleteAccount(third.fetch, "a", "b")).ok).toBe(false);
});

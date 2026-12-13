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

test("server and network failures say nothing was deleted", async () => {
  let { fetch } = server([{ status: 200, body: { access_token: "t" } }, { status: 500 }]);
  expect((await deleteAccount(fetch, "a", "b")).message).toMatch(/Nothing was deleted/);
  ({ fetch } = server([new TypeError("offline")]));
  expect((await deleteAccount(fetch, "a", "b")).ok).toBe(false);
});

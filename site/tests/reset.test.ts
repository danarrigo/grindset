import { expect, test } from "vitest";
import { recoveryRedirect } from "@/lib/confirmation";
import { recoveryToken, requestReset, setPassword } from "@/lib/reset";
import { project } from "@/lib/supabase";
import { server } from "./server";

test("only a recovery link carries a usable token", () => {
  expect(recoveryToken("#access_token=t&type=recovery")).toBe("t");
  expect(recoveryToken("#access_token=t&type=signup")).toBeNull();
  expect(recoveryToken("")).toBeNull();
});

test("a recovery link landing on the confirmation page moves to the reset page", () => {
  expect(recoveryRedirect("#access_token=t&type=recovery")).toBe("/reset-password/#access_token=t&type=recovery");
  expect(recoveryRedirect("#access_token=t&type=signup")).toBeNull();
});

test("reset email returns to grindset.now and never reveals whether the account exists", async () => {
  const { calls, fetch } = server([{ status: 200 }]);
  expect((await requestReset(fetch, "a@example.test")).ok).toBe(true);
  expect(calls[0].url.startsWith(`${project}/auth/v1/recover?redirect_to=`)).toBe(true);
  expect(decodeURIComponent(calls[0].url).endsWith("redirect_to=https://grindset.now/reset-password/")).toBe(true);
  expect(JSON.parse(String(calls[0].options.body))).toEqual({ email: "a@example.test" });
  expect((await requestReset(server([{ status: 429 }]).fetch, "a")).message).toMatch(/Too many/);
});

test("new password is saved with the link's sign-in, and failures explain why", async () => {
  const { calls, fetch } = server([{ status: 200 }]);
  expect((await setPassword(fetch, "tok", "longenough")).ok).toBe(true);
  expect(calls[0].options.method).toBe("PUT");
  expect(calls[0].options.headers.Authorization).toBe("Bearer tok");
  expect((await setPassword(fetch, "tok", "123")).message).toMatch(/at least 6/);
  expect((await setPassword(server([{ status: 401 }]).fetch, "old", "longenough")).message).toMatch(/expired/);
  expect(
    (await setPassword(server([{ status: 422, body: { msg: "New password should be different from the old password." } }]).fetch, "t", "longenough")).message,
  ).toMatch(/different/);
});

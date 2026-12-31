import { expect, test } from "vitest";
import { recoveryRedirect } from "@/lib/confirmation";
import { callbackError, recoveryToken, requestReset, setPassword } from "@/lib/reset";
import { project } from "@/lib/supabase";
import { server } from "./server";

test("only a recovery link carries a usable token", () => {
  expect(recoveryToken("#access_token=t&type=recovery")).toBe("t");
  expect(recoveryToken("#access_token=t&type=signup")).toBeNull();
  expect(recoveryToken("")).toBeNull();
});

test("callback errors are detected without reflecting URL input", () => {
  expect(callbackError("", "#error=access_denied&error_code=otp_expired")).toMatch(/expired/);
  expect(callbackError("?error_description=%3Cscript%3Ebad%3C/script%3E", "")).not.toContain("bad");
  expect(callbackError("", "#access_token=t&type=recovery")).toBeNull();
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

test("asking again within a minute says the link is on its way, as for an unknown address", async () => {
  const again = await requestReset(
    server([{ status: 429, body: { msg: "For security purposes, you can only request this after 52 seconds." } }]).fetch,
    "a@example.test",
  );
  expect(again).toEqual(await requestReset(server([{ status: 200 }]).fetch, "a@example.test"));
  const limit = await requestReset(server([{ status: 429, body: { msg: "email rate limit exceeded" } }]).fetch, "a@example.test");
  expect(limit.ok).toBe(false);
  expect(limit.message).toMatch(/Wait an hour/);
});

test("a password the server would cut off is refused as too long, not too weak", async () => {
  const { calls, fetch } = server([{ status: 200 }]);
  for (const long of ["a".repeat(73), "ü".repeat(37)]) {
    const result = await setPassword(fetch, "tok", long);
    expect(result.ok).toBe(false);
    expect(result.message).toMatch(/too long/);
  }
  expect(calls).toHaveLength(0);
  expect((await setPassword(fetch, "tok", "a".repeat(72))).ok).toBe(true);
});

test("new password is saved with the link's sign-in, and failures distinguish expired links from server errors", async () => {
  const { calls, fetch } = server([{ status: 200 }]);
  expect((await setPassword(fetch, "tok", "longenough")).ok).toBe(true);
  expect(calls[0].options.method).toBe("PUT");
  expect(calls[0].options.headers.Authorization).toBe("Bearer tok");
  expect(calls).toHaveLength(2);
  expect((await setPassword(fetch, "tok", "1234567")).message).toMatch(/at least 8/);
  expect(calls).toHaveLength(2);

  const unauth = await setPassword(server([{ status: 401 }]).fetch, "old", "longenough");
  expect(unauth.ok).toBe(false);
  expect(unauth.expired).toBe(true);
  expect(unauth.message).toMatch(/expired/);

  const forbidden = await setPassword(server([{ status: 403 }]).fetch, "old", "longenough");
  expect(forbidden.expired).toBe(true);

  const serverErr = await setPassword(server([{ status: 503 }]).fetch, "tok", "longenough");
  expect(serverErr.ok).toBe(false);
  expect(serverErr.expired).toBeUndefined();
  expect(serverErr.message).toMatch(/server had a problem/);
  expect(serverErr.message).not.toMatch(/expired/);

  const rateLimited = await setPassword(server([{ status: 429 }]).fetch, "tok", "longenough");
  expect(rateLimited.expired).toBeUndefined();
  expect(rateLimited.message).toMatch(/Too many/);

  expect(
    (await setPassword(server([{ status: 422, body: { msg: "New password should be different from the old password." } }]).fetch, "t", "longenough")).message,
  ).toMatch(/different/);
});

test("a saved password signs every device out, and a failed sign-out changes nothing for the person", async () => {
  for (const answer of [{ status: 204 }, { status: 500 }, new Error("offline")]) {
    const { calls, fetch } = server([{ status: 200 }, answer]);
    const result = await setPassword(fetch, "tok", "longenough");
    expect(result.ok).toBe(true);
    expect(result.message).toMatch(/Password changed/);
    expect(calls[1].url).toBe(`${project}/auth/v1/logout?scope=global`);
    expect(calls[1].options.method).toBe("POST");
    expect(calls[1].options.headers.Authorization).toBe("Bearer tok");
  }
});

test("a password that was not saved signs nobody out", async () => {
  for (const status of [401, 422, 503]) {
    const { calls, fetch } = server([{ status }]);
    expect((await setPassword(fetch, "tok", "longenough")).ok).toBe(false);
    expect(calls).toHaveLength(1);
  }
});

import assert from "node:assert/strict";
import test from "node:test";

import { adminHeaders, emails, prepareAccounts, removeAccounts } from "../../tool/live_accounts.mjs";

const url = "https://abcdefghijklmnopqrst.supabase.co";
const admin = "https://abcdefghijklmnopqrst.supabase.co/auth/v1/admin/users";
const publishableKey = "sb_publishable_test";
const secretKey = "sb_secret_test";

function auth(pages, { failOn } = {}) {
  const calls = [];
  let created = 0;
  const fetcher = async (target, options = {}) => {
    const method = options.method ?? "GET";
    calls.push({ target, method, options });
    const reply = (status, body) => ({ ok: status >= 200 && status < 300, status, json: async () => body });
    if (failOn === method) return reply(500, { msg: "boom" });
    if (method === "GET") {
      const page = Number(new URL(target).searchParams.get("page"));
      return reply(200, { users: pages[page - 1] ?? [] });
    }
    if (method === "DELETE") return reply(200, {});
    const { email } = JSON.parse(options.body);
    created++;
    return reply(200, { id: `new-${created}`, email });
  };
  return { fetcher, calls };
}

test("a secret key goes only in the apikey header; a legacy service key is also the bearer", () => {
  assert.deepEqual(adminHeaders("sb_secret_abc"), { apikey: "sb_secret_abc" });
  assert.deepEqual(adminHeaders("eyJlegacy"), { apikey: "eyJlegacy", Authorization: "Bearer eyJlegacy" });
});

test("a missing or publishable secret key is refused before any call", async () => {
  const { fetcher, calls } = auth([[]]);
  await assert.rejects(removeAccounts({ url, secretKey: "", fetcher }), /SUPABASE_SECRET_KEY secret is not set/);
  await assert.rejects(removeAccounts({ url, secretKey: "sb_publishable_x", fetcher }), /publishable key/);
  assert.equal(calls.length, 0);
});

test("removing deletes only the two acceptance accounts, on every page", async () => {
  const page1 = [
    { id: "keep-1", email: "daniel@example.com" },
    { id: "old-1", email: emails[0] },
    ...Array.from({ length: 998 }, (_, i) => ({ id: `other-${i}`, email: `user${i}@example.com` })),
  ];
  const page2 = [
    { id: "old-2", email: emails[1] },
    { id: "keep-2", email: "lockin-acceptance-someone@example.com" },
  ];
  const { fetcher, calls } = auth([page1, page2]);
  assert.equal(await removeAccounts({ url, secretKey, fetcher }), 2);
  const deleted = calls.filter((call) => call.method === "DELETE").map((call) => call.target);
  assert.deepEqual(deleted, [`${admin}/old-1`, `${admin}/old-2`]);
  assert.equal(calls.filter((call) => call.method === "GET").length, 2);
});

test("preparing replaces old accounts with two new confirmed ones", async () => {
  const { fetcher, calls } = auth([[{ id: "old-1", email: emails[0] }]]);
  let n = 0;
  const credentials = await prepareAccounts({ url, publishableKey, secretKey, fetcher, password: () => `pw-${++n}` });
  assert.deepEqual(credentials, {
    url,
    key: publishableKey,
    accounts: [
      { email: emails[0], password: "pw-1", id: "new-1" },
      { email: emails[1], password: "pw-2", id: "new-2" },
    ],
  });
  assert.deepEqual(calls.map((call) => call.method), ["GET", "DELETE", "POST", "POST"]);
  const created = calls.filter((call) => call.method === "POST").map((call) => JSON.parse(call.options.body));
  assert.deepEqual(created[0], { email: emails[0], password: "pw-1", email_confirm: true });
  assert.ok(calls.every((call) => call.options.headers.apikey === secretKey));
});

test("the test's own rules hold for the accounts made", () => {
  assert.equal(emails.length, 2);
  assert.ok(emails.every((email) => email.startsWith("lockin-acceptance-")));
});

test("new passwords are long and different each time", async () => {
  const { fetcher } = auth([[]]);
  const { accounts } = await prepareAccounts({ url, publishableKey, secretKey, fetcher });
  assert.notEqual(accounts[0].password, accounts[1].password);
  assert.ok(accounts.every((account) => account.password.length >= 32));
});

test("a key that is not publishable is refused before any call", async () => {
  const { fetcher, calls } = auth([[]]);
  await assert.rejects(prepareAccounts({ url, publishableKey: secretKey, secretKey, fetcher }), /publishable key/);
  assert.equal(calls.length, 0);
});

test("an Auth error fails with its status", async () => {
  await assert.rejects(removeAccounts({ url, secretKey, fetcher: auth([[]], { failOn: "GET" }).fetcher }), /answered 500/);
  await assert.rejects(
    prepareAccounts({ url, publishableKey, secretKey, fetcher: auth([[]], { failOn: "POST" }).fetcher }),
    /answered 500 to POST/,
  );
});

test("a create answer without the new account fails", async () => {
  const fetcher = async (target, options = {}) => ({
    ok: true,
    status: 200,
    json: async () => (options.method === "POST" ? { id: "x", email: "someone-else@example.com" } : { users: [] }),
  });
  await assert.rejects(prepareAccounts({ url, publishableKey, secretKey, fetcher }), /did not return the new account/);
});

test("an answer that is not a user list fails instead of deleting nothing", async () => {
  const fetcher = async () => ({ ok: true, status: 200, json: async () => ({ message: "no" }) });
  await assert.rejects(removeAccounts({ url, secretKey, fetcher }), /did not return a list of users/);
});

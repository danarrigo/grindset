// Gives the live cloud sync test two new, empty acceptance accounts for each
// run, and deletes them afterwards with all their data:
//   node tool/live_accounts.mjs prepare <credentials file>
//   node tool/live_accounts.mjs remove
// It only ever deletes the accounts named in `emails`.
import { randomBytes } from "node:crypto";
import { writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

import { projectRef } from "./hosted_migrations.mjs";

export const emails = [
  "lockin-acceptance-ci-1@example.com",
  "lockin-acceptance-ci-2@example.com",
];

const perPage = 1000;

export function adminHeaders(secretKey) {
  if (!secretKey) {
    throw new Error("The SUPABASE_SECRET_KEY secret is not set, so the live test accounts cannot be made.");
  }
  if (secretKey.startsWith("sb_publishable_")) {
    throw new Error("SUPABASE_SECRET_KEY holds a publishable key. It must be the project's secret key.");
  }
  return secretKey.startsWith("sb_secret_")
    ? { apikey: secretKey }
    : { apikey: secretKey, Authorization: `Bearer ${secretKey}` };
}

function client(url, secretKey, fetcher) {
  const base = `https://${projectRef(url)}.supabase.co/auth/v1/admin/users`;
  const headers = adminHeaders(secretKey);
  return async (path, options = {}) => {
    const response = await fetcher(`${base}${path}`, {
      ...options,
      headers: { ...headers, Accept: "application/json", "Content-Type": "application/json" },
    });
    if (!response.ok) {
      throw new Error(`Supabase Auth answered ${response.status} to ${options.method ?? "GET"} admin/users${path.split("?")[0]}.`);
    }
    return response.json();
  };
}

export async function removeAccounts({ url, secretKey, fetcher = fetch }) {
  const call = client(url, secretKey, fetcher);
  const found = [];
  for (let page = 1; ; page++) {
    const body = await call(`?page=${page}&per_page=${perPage}`);
    const users = body?.users;
    if (!Array.isArray(users)) {
      throw new Error("Supabase Auth did not return a list of users.");
    }
    found.push(...users.filter((user) => emails.includes(user.email)));
    if (users.length < perPage) break;
  }
  for (const user of found) {
    await call(`/${user.id}`, { method: "DELETE" });
  }
  return found.length;
}

export async function prepareAccounts({ url, publishableKey, secretKey, fetcher = fetch, password = newPassword }) {
  if (!publishableKey?.startsWith("sb_publishable_")) {
    throw new Error("SUPABASE_PUBLISHABLE_KEY must be the project's publishable key (sb_publishable_...).");
  }
  await removeAccounts({ url, secretKey, fetcher });
  const call = client(url, secretKey, fetcher);
  const accounts = [];
  for (const email of emails) {
    const secret = password();
    const user = await call("", {
      method: "POST",
      body: JSON.stringify({ email, password: secret, email_confirm: true }),
    });
    if (typeof user?.id !== "string" || user.email !== email) {
      throw new Error(`Supabase Auth did not return the new account for ${email}.`);
    }
    accounts.push({ email, password: secret, id: user.id });
  }
  return { url: `https://${projectRef(url)}.supabase.co`, key: publishableKey, accounts };
}

function newPassword() {
  return randomBytes(24).toString("base64url");
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const [command, file] = process.argv.slice(2);
  const settings = {
    url: process.env.SUPABASE_URL,
    publishableKey: process.env.SUPABASE_PUBLISHABLE_KEY,
    secretKey: process.env.SUPABASE_SECRET_KEY,
  };
  try {
    if (command === "prepare" && file) {
      const credentials = await prepareAccounts(settings);
      writeFileSync(file, JSON.stringify(credentials), { mode: 0o600 });
      console.log(`Made ${credentials.accounts.length} new live test accounts.`);
    } else if (command === "remove") {
      console.log(`Deleted ${await removeAccounts(settings)} live test accounts.`);
    } else {
      throw new Error("Use: node tool/live_accounts.mjs prepare <file> | remove");
    }
  } catch (error) {
    console.log(`::error::${error.message}`);
    process.exit(1);
  }
}

import assert from "node:assert/strict";
import { readdirSync } from "node:fs";
import test from "node:test";

import { check, migrationName, missingMigrations, projectRef } from "../../tool/hosted_migrations.mjs";

const url = "https://abcdefghijklmnopqrst.supabase.co";
const files = ["202612160001_earned_time_enabled_at.sql", "202612160002_study_periods.sql"];

function answer(body, status = 200) {
  const calls = [];
  const fetcher = async (target, options) => {
    calls.push({ target, options });
    return { ok: status >= 200 && status < 300, status, json: async () => body };
  };
  return { fetcher, calls };
}

test("a migration's name is its file name after the version", () => {
  assert.equal(migrationName("202612160002_study_periods.sql"), "study_periods");
});

test("every repository migration file has a name the check can read", () => {
  const local = readdirSync(new URL("../../supabase/migrations/", import.meta.url));
  assert.ok(local.length > 0);
  for (const file of local) migrationName(file);
});

test("all applied passes and reads the project's migrations with the token", async () => {
  const { fetcher, calls } = answer([
    { version: "20261216070000", name: "earned_time_enabled_at" },
    { version: "20261216073038", name: "study_periods" },
  ]);
  assert.equal(await check({ files, url, token: "token", fetcher }), 2);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].target, "https://api.supabase.com/v1/projects/abcdefghijklmnopqrst/database/migrations");
  assert.equal(calls[0].options.headers.Authorization, "Bearer token");
});

test("one missing migration fails and names it", async () => {
  const { fetcher } = answer([{ version: "20261216070000", name: "earned_time_enabled_at" }]);
  await assert.rejects(
    check({ files, url, token: "token", fetcher }),
    /Not applied on the hosted project: 202612160002_study_periods\.sql\./,
  );
});

test("extra hosted migrations do not fail the check", () => {
  const hosted = [
    { version: "1", name: "earned_time_enabled_at" },
    { version: "2", name: "study_periods" },
    { version: "3", name: "applied_from_the_dashboard" },
  ];
  assert.deepEqual(missingMigrations(files, hosted), []);
});

test("the same name under another version counts as applied", () => {
  assert.deepEqual(missingMigrations(["202612160002_study_periods.sql"], [{ version: "20261216073038", name: "study_periods" }]), []);
});

test("a matching version under another name does not count as applied", () => {
  assert.deepEqual(
    missingMigrations(["202612160002_study_periods.sql"], [{ version: "202612160002", name: "something_else" }, { version: "9" }]),
    ["202612160002_study_periods.sql"],
  );
});

test("a malformed file name fails", () => {
  for (const file of ["study_periods.sql", "202612160002-study_periods.sql", "202612160002_study_periods.sql.bak", "202612160002_.sql"]) {
    assert.throws(() => missingMigrations([file], []), /is not named <version>_<name>\.sql/, file);
  }
});

test("two files with the same name fail", () => {
  assert.throws(
    () => missingMigrations(["1_study_periods.sql", "2_study_periods.sql"], [{ version: "3", name: "study_periods" }]),
    /More than one migration file is named study_periods\./,
  );
});

test("a missing token fails before calling the API", async () => {
  const { fetcher, calls } = answer([]);
  for (const token of [undefined, ""]) {
    await assert.rejects(check({ files, url, token, fetcher }), /SUPABASE_ACCESS_TOKEN secret is not set/);
  }
  assert.equal(calls.length, 0);
});

test("an API error fails with its status", async () => {
  const { fetcher } = answer({ message: "Unauthorized" }, 401);
  await assert.rejects(check({ files, url, token: "token", fetcher }), /answered 401/);
});

test("an answer that is not a list fails", async () => {
  const { fetcher } = answer({ migrations: [] });
  await assert.rejects(check({ files, url, token: "token", fetcher }), /did not return a list/);
});

test("the project ref comes from the Supabase URL", () => {
  assert.equal(projectRef(url), "abcdefghijklmnopqrst");
  assert.equal(projectRef(`${url}/`), "abcdefghijklmnopqrst");
  for (const bad of [undefined, "", "http://abc.supabase.co", "https://example.com", "https://abc.supabase.co.evil.com"]) {
    assert.throws(() => projectRef(bad), /SUPABASE_URL must be/, String(bad));
  }
});

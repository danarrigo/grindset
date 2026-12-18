// Fails a release while a file in supabase/migrations is not applied on the
// hosted project: node tool/hosted_migrations.mjs
// The hosted project records its own timestamps as versions, so files and
// applied migrations are matched by name.
import { readdirSync } from "node:fs";
import { fileURLToPath } from "node:url";

const migrationFile = /^(\d+)_([a-z0-9_]+)\.sql$/;

export function migrationName(file) {
  const match = migrationFile.exec(file);
  if (!match) {
    throw new Error(`supabase/migrations/${file} is not named <version>_<name>.sql.`);
  }
  return match[2];
}

export function projectRef(url) {
  const match = /^https:\/\/([a-z0-9]+)\.supabase\.co\/?$/.exec(url ?? "");
  if (!match) {
    throw new Error("SUPABASE_URL must be https://<project ref>.supabase.co.");
  }
  return match[1];
}

export function missingMigrations(files, hosted) {
  const names = files.map(migrationName);
  const repeated = names.filter((name, index) => names.indexOf(name) !== index);
  if (repeated.length > 0) {
    throw new Error(`More than one migration file is named ${[...new Set(repeated)].join(", ")}.`);
  }
  const applied = new Set(hosted.map((migration) => migration.name).filter(Boolean));
  return files.filter((file) => !applied.has(migrationName(file)));
}

export async function hostedMigrations(ref, token, fetcher = fetch) {
  const response = await fetcher(`https://api.supabase.com/v1/projects/${ref}/database/migrations`, {
    headers: { Authorization: `Bearer ${token}`, Accept: "application/json" },
  });
  if (!response.ok) {
    throw new Error(`The Supabase Management API answered ${response.status} when listing migrations.`);
  }
  const body = await response.json();
  if (!Array.isArray(body)) {
    throw new Error("The Supabase Management API did not return a list of migrations.");
  }
  return body;
}

export async function check({ files, url, token, fetcher = fetch }) {
  if (!token) {
    throw new Error("The SUPABASE_ACCESS_TOKEN secret is not set, so the hosted migrations cannot be checked.");
  }
  const ref = projectRef(url);
  const missing = missingMigrations(files, await hostedMigrations(ref, token, fetcher));
  if (missing.length > 0) {
    throw new Error(
      `Not applied on the hosted project: ${missing.join(", ")}. Apply them before releasing.`,
    );
  }
  return files.length;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  try {
    const files = readdirSync(new URL("../supabase/migrations/", import.meta.url))
      .filter((file) => !file.startsWith("."))
      .sort();
    const count = await check({
      files,
      url: process.env.SUPABASE_URL,
      token: process.env.SUPABASE_ACCESS_TOKEN,
    });
    console.log(`All ${count} migrations are applied on the hosted project.`);
  } catch (error) {
    console.log(`::error::${error.message}`);
    process.exit(1);
  }
}

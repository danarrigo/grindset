# Supabase deployment

## Project and client configuration

- Project: **lockin**, ref `fajonmibrspfdozldjap`.
- Region: Sydney, `ap-southeast-2`.
- API URL: `https://fajonmibrspfdozldjap.supabase.co`.
- Created in the owner's existing free organization after the owner explicitly approved the quoted project cost of **$0/month**.
- The public publishable key is set in `config.local.json`, which git ignores, and in the repository variable `SUPABASE_PUBLISHABLE_KEY`. `SUPABASE_URL` is set next to it. App builds use no service-role key.

The developer MCP URLs in `.mcp.json`, which git ignores, point at this project ref. The adapter running at the time cached its earlier connection. Reload Pi before you rely on the narrower URL scope. Do not use this connection for other projects.

## Applied migrations

Applied through the signed-in Supabase MCP migration tool or the Management API. The release workflow checks with `tool/hosted_migrations.mjs` that none is missing:

| Repository source | Hosted migration version | Hosted name |
| --- | --- | --- |
| `202611100001_usage.sql` | `20261113004427` | `usage` |
| `202611110001_shared_state.sql` | `20261113004545` | `shared_state` |
| `202611130001_function_grants.sql` | `20261113005118` | `function_grants` |
| `202611180001_delete_account.sql` | `20261118133837` | `delete_account` |
| `202611200001_focus_hours.sql` | `20261120114433` | `focus_hours` |
| `202611200002_strict_mode.sql` | `20261120123717` | `strict_mode` |
| `202611230001_focus_hours_saved.sql` | `20261126063616` | `focus_hours_saved` |
| `202611250001_unlock_checks.sql` | `20261125152251` | `unlock_checks` |
| `202612020001_ai_passes.sql` | `20261202105237` | `ai_passes` |
| `202612110001_earned_time.sql` | `20261211093533` | `earned_time` |
| `202612110002_revoke_device.sql` | `20261211093546` | `revoke_device` |
| `202612140001_revoke_device_hardening.sql` | `20261214115118` | `revoke_device_hardening` |
| `202612160001_earned_time_enabled_at.sql` | `20261216053503` | `earned_time_enabled_at` |
| `202612160002_study_periods.sql` | `20261216073038` | `study_periods` |
| `202612160003_study_periods_delete.sql` | `20261216104836` | `study_periods_delete` |
| `202612180001_audit_hardening.sql` | `20261218030634` | `audit_hardening` |
| `202612180002_device_takeover.sql` | `20261218114307` | `device_takeover` |
| `202612190001_ai_pass_grants.sql` | `20261219071153` | `ai_pass_grants` |
| `202612190002_longer_ai_passes.sql` | `20261219110442` | `longer_ai_passes` |
| `202612210001_pass_retry.sql` | `20261221095355` | `pass_retry` |
| `202612210002_takeover_session_and_pass_owner.sql` | `20261221120644` | `takeover_session_and_pass_owner` |
| `202612220001_weekend_limits.sql` | `20261222134114` | `weekend_limits` |
| `202612250001_usage_updated_at.sql` | `20261225092143` | `usage_updated_at` |
| `202612250002_finished_focus.sql` | `20261225092201` | `finished_focus` |
| `202612270001_rule_counted_from.sql` | `20261227100625` | `rule_counted_from` |
| `202612270002_delete_old_usage.sql` | `20261227100631` | `delete_old_usage` |
| `202612290001_earned_time_kept_start.sql` | `20261229164359` | `earned_time_kept_start` |

MCP gives each migration a deployment timestamp and does not keep the version from the local filename. Before you use the CLI's `db push`, match the migration history against this table. Do not replay DDL that is already applied. The deployment seeded no application rows or Auth users.

## Hosted privilege difference and fix

By default, hosted Supabase grants EXECUTE on functions directly to `anon` and `authenticated`. The original migrations revoked PUBLIC, which left those direct grants in place. A POST to `apply_shared_changes` with only the public key at first reached its auth guard and returned HTTP 400 with `P0001`. The auth guard rejected it, but anonymous callers should never reach the security definer function at all.

The third migration revokes the direct grants explicitly, then grants `authenticated` only the intended RPC and source validator. The local SQL bootstrap now reproduces the hosted defaults. The new grant check failed before this migration and passed after it, along with the existing SQL and RLS suite for two users.

After the live fix:

- The same anonymous HTTP RPC call returns **401 with `42501`, permission denied**.
- All five application tables have RLS on.
- Anonymous device reads and anonymous RPC calls are denied.
- Signed-in RPC calls are allowed. Direct inserts into shared state by signed-in users are denied.
- Source validation accepts app identifiers and hosts, and rejects executable paths and full URLs.

The security advisors no longer report anonymous calls to security definer functions. Two informational findings about missing policies on the private `shared_heads` and `shared_receipts` tables are intended. The warning about a security definer function for signed-in users refers to the intended RPC, which checks the owner. Do not silence these by granting direct table access or removing the RPC's owner checks.

## Hosted client acceptance, 2026-11-13

`test/live_cloud_sync_test.dart` passed against this deployed project. It used three separate Supabase clients with SQLite journals stored in files, two for one account and one for a second account. It covered these areas:

- Verifying real signup tokens, Auth users with confirmed email, local sign-out and password login.
- Shared rules, source links, budgets, schedules, the timezone, the active session and history that finished early. Focus blocklists stayed on each device.
- Uploading and downloading confirmed usage, the union of overlapping intervals across devices, and upload acknowledgements.
- An offline edit with the network turned off, a failed request, a conflict on the server, an explicit retry and both clients ending up in the same state.
- Reads by the second account without a filter, and a write with a forged owner rejected with `42501`.
- Local reset, cloud records kept, another client refreshing its token, and a new local device ID with tracking and alerts off.

Two throwaway accounts were created through the supported server-side Auth signup link API. The clients verified real confirmation tokens. No JWTs or Auth database rows were made up. The admin credential stayed in the memory of the server process, never in app builds or in the temporary client credential file. Afterwards both test accounts, their application rows deleted by cascade and the temporary credentials were removed. All six account and application counts that were checked returned zero. Email confirmation stayed required.

The first hosted run failed with `FormatException: Shared sync revisions are not ordered.` Dart's PostgREST SDK sorts in descending order by default. Downloads by revision now ask for ascending order explicitly. The loopback fixture was fixed to follow the requested sort. Its existing pagination regression with 513 rows failed before the client fix and passed after it. Earlier green CI runs and builds, including `5f3ac3c`, do not have this client fix.

To opt in, set `GRINDSET_LIVE_AUTH_FILE` to a private JSON file. It holds `url`, a public publishable `key`, and two `accounts`, each with `email`, `password`, `id` and a signup `token_hash` for an unconfirmed account. Emails must start with `lockin-acceptance-`. Use only empty throwaway accounts. Run `flutter test test/live_cloud_sync_test.dart`. Without that environment variable, the test is skipped. The test writes cloud data and does not create or delete accounts. The operator must clean up only the accounts they created, through a trusted server-side path. Never put an admin key in this file.

## Installed client acceptance, 2026-11-13, `14b597f`

The successful CI run `43403540374` supplied the real Windows release and the x64 Android debug APK. Windows used its own `--data-dir`, and Android ran on the dedicated API 36.1 AVD. The real Windows **Create account** form requested a signup email, which arrived in the inbox the owner approved. The owner clicked its confirmation button, then both installed apps signed in with the same real account and password. Windows showed a successful sync. The agent did not make up, inject or collect any confirmation token, and email confirmation stayed required.

Separate snapshots of the two native SQLite journals confirmed the following:

- Both had the same cloud owner and different device IDs. Android adopted the first confirmed account timezone, `Asia/Jakarta`, instead of its local default `Asia/Bangkok`.
- Android's real **Lock in** button synced one focus session from `10:17:39.245523 UTC` to `10:42:39.245523 UTC`, with the same IDs and deadlines on both devices and no shared changes pending. Both journals kept one finished history entry and did not start another phase by themselves.
- The Android rule editor synced a named activity with two domains and its shared budget of 30 minutes. Android's focus block flag stayed true, while the flag Windows downloaded stayed false.
- Android downloaded 32 closed Windows usage intervals observed by the OS, unchanged, including their IDs, device IDs, sources and confirmed timestamps. None of this usage was seeded or extended across an offline gap.

The account the owner approved is kept. It is not a throwaway `lockin-acceptance-*` fixture. Do not delete it or its cloud records with the cleanup steps for throwaway accounts above. Temporary credentials stay outside git in local storage only the owner can read.

## Evidence limits

The earlier controller test covers hosted Auth, RLS and offline reconciliation. The later run with installed apps covers real confirmation from the inbox and shared state and usage from Windows to the emulator. It does not cover reliability on physical Android phones or every offline conflict flow in installed apps. After confirming the account, the confirmation link redirected to the default localhost address, which was not reachable. That was a real onboarding bug, even though password sign-in worked. The public Grindset page now lives at `https://danarrigo.github.io/grindset-releases/confirmed/`. New clients ask for it explicitly when signing up or resending. The owner then saved it as the hosted Auth Site URL by hand, because the available MCP OAuth token lacks the `auth_config_read` and `auth_config_write` permissions. A direct request to the real verification endpoint with an invalid test token now returns HTTP 303 to the exact HTTPS confirmation path, and that page returns HTTP 200. This confirms the live default redirect without changing any account. The live page in a browser also passed separate checks for a successful callback, an expired link, a direct visit, the mobile layout and URL cleanup. A fresh round trip through inbox confirmation has not been repeated. Email confirmation must stay on. Native notification delivery and downloading data again on Android after reset are still separate checks. No Auth settings were weakened to make a test pass.

The paused `lotorix` project, `hoyilrdpusfezwcrbvoz`, was deleted through the supported Management API with separate approval, after checking its name, organization and inactive state. Deletion returned HTTP 200, and reading the project afterwards returned 404. The `lockin` project was not deleted.

## Account deletion, 2026-11-18

Applied through the Supabase MCP migration tool after checking that all five public tables reference `auth.users` with `ON DELETE CASCADE`, directly or through `devices`. An anonymous `POST /rest/v1/rpc/delete_account` with the publishable key returns **401 with `42501`**. A live transaction that was rolled back created two fixture users and synced a setting as one of them. It then called `delete_account()` as that user and found no rows left for them, while the other user's rows remained. No fixture users were kept. The advisor's warning about `delete_account` as a security definer function for signed-in users is intended, because it can delete only the caller.

## Focus hours, 2026-11-20

`202611200001_focus_hours.sql` was applied through the Supabase MCP migration tool after CI's database job passed on the follow-up to `4e4abf8`. That job runs the migrations from scratch plus `test/sql/focus_hours.sql`. The migration adds the internal helper `validate_schedules(jsonb)` and lets `validate_shared_value` accept the shared setting `focus_hours`. Live checks afterwards: the live validator contains `focus_hours`. `authenticated` and `anon` cannot execute `validate_schedules` or `validate_shared_value`. `authenticated` can still execute `apply_shared_changes`. Clients older than v1.6.9 reject an incoming `focus_hours` setting, so update every device before any device turns Focus hours on.

## Strict mode, 2026-11-20

`202611200002_strict_mode.sql` lets `validate_shared_value` accept the shared setting `strict_mode`, with the value `{"enabled": bool}`. `test/sql/strict_mode.sql` covers it. It was applied through the Supabase MCP migration tool after CI passed on `6144d8e`. Live checks afterwards: the validator contains `strict_mode`. `authenticated` and `anon` cannot execute `validate_shared_value`. `authenticated` can still execute `apply_shared_changes`. Clients older than v1.6.9 reject an incoming `strict_mode` setting, so update every device before any device turns strict mode on.

## AI passes, 2026-12-02

`202612020001_ai_passes.sql` adds the add-only `ai_passes` table, and `test/sql/ai_passes.sql` covers it. It was applied through the Supabase Management API as hosted migration `20261202105237`, named `ai_passes`, before this change was merged. A client with the change cannot sync usage without the table. Live checks afterwards: row security is on, the only policies are `owner_read` and `owner_add` for `authenticated`, and `authenticated` has only SELECT and INSERT. No test accounts or rows were created, and no pass has run end to end against the hosted project yet. Released clients never query the table.

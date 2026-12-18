## Proof
**Verification level:** 3 - High risk - it changes the release `publish` gate and handles two new secrets.

### Tasks
| Task | Result |
|---|---|
| Hosted migration check runs only for a release, and `publish` waits for it | Done |
| Migrations are matched by name, not version | Done |
| Hosted list read from the Supabase Management API with `SUPABASE_ACCESS_TOKEN`, project ref taken from `vars.SUPABASE_URL` | Done |
| Missing secret, API error, bad URL, malformed or duplicate file name, or a missing migration fails with `::error::` | Done |
| Comparison script has unit tests in the existing `node --test` step | Done |
| Live Supabase test job runs only on pushes to `main` and on manual runs | Done |
| Live job does not block `publish` | Done |
| Live credentials written with `umask 077` to `$RUNNER_TEMP`, deleted in an always-run step; warning and skip when the secret is empty | Done |
| Live job has its own concurrency group | Done |
| JUnit 4.13.2 added as a test-only dependency (nothing else) | Done |
| Kotlin unit tests for AppBlocker, TrackingRuntime, UsageReader, RuntimePreferences | Done |
| `android` CI job runs the unit tests for both flavors | Done |

### Tests
- New migration-check tests (13): all applied passes; one missing fails and names the file; extra hosted names pass; same name under another version passes; same version under another name fails; malformed names fail; duplicate names fail; missing token fails without calling the API; API error fails with its status; a non-list answer fails; project ref parsing accepts only `https://<ref>.supabase.co`; every real migration file has a readable name.
- New Kotlin tests (24, run for both flavors): blocked-period saving, reading and 3-day pruning; recent-activity replay (which app is in front); when a closed block screen may return; system apps are never blocked; block progress and the "time left" text; permission problem order; dropping a check older than "Go home"; block time and usage range arguments; when a usage read counts as interrupted; blocked time removed from usage intervals; legacy settings copied with their types.
- CI totals: Node 27 passed, 0 failed. Flutter 380 passed, 1 skipped (the live test, as before on branches). Both Gradle unit-test tasks ran and passed.

### Checks
| Check | Command | Result |
|---|---|---|
| Node unit tests (local) | `node --test extension/*.test.js test/site/*.test.mjs test/tool/*.test.mjs` | Pass, 27/27 |
| Migration script failure messages (local) | ran the script without the token, and with a wrong URL | Both print `::error::` and exit 1 |
| Live-credentials step (local simulation) | ran the step's shell with an empty and a filled secret | Empty: warning, test skipped. Filled: file is owner-only (`-rw-------`), env var set |
| Workflow lint | `actionlint` (installed in scratch, not added to the repo) | Pass |
| CI: release-plan, checks, database, website, android, windows | push to `ci/close-test-gaps` | All passed |
| CI: Android unit tests | `./android/gradlew -p android :app:testSideloadDebugUnitTest :app:testPlayDebugUnitTest` | Pass, in the `android` job |
| `flutter analyze` / `flutter test` | in CI `checks` | Pass. No Dart files changed. |

### Files changed
- `tool/hosted_migrations.mjs` - new script: checks every local migration is applied on the hosted project, matched by name
- `test/tool/hosted_migrations.test.mjs` - unit tests for that script
- `.github/workflows/verify.yml` - new `Hosted migrations` job (release only, required by `publish`), new `Live cloud sync` job (main and manual runs only, not required by `publish`), Android unit tests in the `android` job, new test folder added to the Node step
- `android/app/build.gradle.kts` - adds `testImplementation("junit:junit:4.13.2")`
- `android/app/src/main/kotlin/app/grindset/AppBlocker.kt`, `TrackingRuntime.kt`, `UsageReader.kt`, `RuntimePreferences.kt` - pure logic moved into small top-level functions. Behaviour is unchanged.
- `android/app/src/test/kotlin/app/grindset/*Test.kt` - 4 new test files

### Check it yourself
1. Add two repository secrets: `SUPABASE_ACCESS_TOKEN` (a Supabase personal access token that can read the project's database) and `GRINDSET_LIVE_AUTH_FILE` (the whole JSON file the live test uses).
2. Open the CI run linked below and check every job is green, then open the `android` job and find the "Run the Android unit tests" step.
3. Run `Verify and build` by hand on `main` (Actions tab, Run workflow). `Live cloud sync` should run the live test, or show a warning if the secret is missing.
4. Locally, run `SUPABASE_URL=https://<ref>.supabase.co SUPABASE_ACCESS_TOKEN=<token> node tool/hosted_migrations.mjs`. It should print "All 15 migrations are applied on the hosted project."

### Not verified & risks
- **The migration check has never called the real hosted project.** It runs only on a release, and this sandbox cannot reach supabase.com or api.supabase.com. Its logic is proven by unit tests with a fake API. If the token lacks read access to migrations, or the API returns a migration without a `name`, the first release will be blocked. It fails safely, but it may need a fix then. Running step 4 above before the next release removes this risk.
- **The endpoint comes from a search summary, not the docs page.** I could not open Supabase's docs directly, so `GET https://api.supabase.com/v1/projects/{ref}/database/migrations` is taken from a search summary of the "List migration history" reference page. That summary says it returns `version` and an optional `name`, and needs the `database:read` scope or the `database_migrations_read` permission.
- **The live job has not run.** It runs only on `main` and manual runs, so it was skipped on this branch. Its credentials step was checked with a local simulation, but the live test itself has not run in CI.
- **Kotlin tests were not run locally.** This sandbox has no Android SDK or Flutter (dl.google.com is blocked). CI compiled and ran them for both flavors. Gradle does not print the number of tests, so the count of 24 comes from the source.
- **The live job may show as cancelled.** With its concurrency group, a third push to `main` while one live run is active and another is waiting replaces the waiting run. That run then shows as cancelled. It does not affect `publish`.
- **The refactor risks a small behaviour change.** It keeps the same checks in the same order, including short-circuits, but no device test was run (out of scope).

### Decisions & assumptions
- Two local files with the same migration name now fail the check. Matching by name cannot prove both were applied. Today all 15 names are unique.
- Every non-hidden file in `supabase/migrations/` must be named `<digits>_<lowercase_name>.sql`, so stray files such as `.bak` copies fail.
- The new tests live in `test/tool/`, and that folder was added to the Node step's file list.
- The Android unit tests run after the two debug builds, because those builds write the Gradle wrapper the step calls. They still run after `flutter pub get`, within the existing 4 GB CI setup.
- The live job gets its Supabase URL and key from the credentials file, as the test requires. The workflow-wide `SUPABASE_URL` and key are still set.
- I suggest AGENTS.md mention the two new secrets, and that a release now fails until `SUPABASE_ACCESS_TOKEN` is set. I did not edit it, as asked.

### Links
- Branch: `ci/close-test-gaps`
- Commits: `538c0f6` (CI), `91df569` (Android tests)
- CI: passed - https://github.com/danarrigo/grindset/actions/runs/50200238159

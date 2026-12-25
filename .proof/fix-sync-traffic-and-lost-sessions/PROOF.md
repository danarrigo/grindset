## Proof
**Verification level:** 3 High risk - database migrations and shared sync code.

Both fixes are finished and pushed. The app and the two new migrations are not live yet: apply the migrations first (see "Not verified & risks").

### Tasks

| Task | Result | Note |
| --- | --- | --- |
| Server records when a usage row last changed (first run) | Done | Kept as it was; its SQL test still passes. |
| Different ends of one session get different mutation ids (first run) | Done | Kept as it was, with its test. |
| Ask only for usage changed since the cursor minus 2 minutes, without own rows | Done | Own rows are left out from the second sync on. |
| Without a cursor, download the last 7 days by end time | Done | Happens once per device, or after a reset. |
| Cursor is the server time from the start of the same sync | Done | Saved only when the whole sync succeeded, also with no new rows. It survives a restart, goes with a reset, and stays put if the answer has no readable time. |
| Page changes by time and id, with the server's own time text | Done | Also tested with ids that contain quotes, commas and brackets. |
| No more hourly 7 day download of usage | Done | AI passes and study periods keep their own hourly window. |
| Nothing gets lost compared with today | Done | Usage uploaded days late arrives at the next sync. |
| Dart tests for part 1 with a controllable server clock | Done | All requested cases are there. |
| New migration so a finished session never blocks the next one | Done | Compared line by line with the old function: only the requested part and its variable differ. |
| Paused, same-id, history and "older does not overwrite newer" rules stay | Done | Covered in the app tests and the SQL tests. |
| Same rule in the fake server | Done | |
| Dart and SQL tests for part 2, with both sides of the one minute limit | Done | 59 seconds left may be replaced, 61 seconds may not. |
| Correct docs/shared-sync.md | Done | Only the sentences about replacing the active session. |
| Check test/live_cloud_sync_test.dart | Done | Read, not run. No expectation needed changing: it checks which rows arrive, not how they are requested. It does need the first migration on the hosted project. |

### Tests
- **Usage, 11 new tests:** no repeats after two minutes, also after 800 rows at once; a row that commits late; a row another device extends; an upload for a day weeks ago; 1,300 changed rows while one changes between pages; a download that stops halfway, and one where a later step fails; restart and reset; own rows; a fast and a slow device clock; an answer without server time.
- **Usage, 1 updated test:** the 7 day window is now repeated only for AI passes and study periods.
- **Focus, 8 new tests:** the three cases with a clock 10 seconds ahead, the offline device, both sides of the one minute limit, a paused session, and an older finished session.
- **SQL:** 11 cases of the new rule added to the shared state test.
- **Shown to fail without the fix:** nine of the usage tests, including the updated one, fail on the previous app code. The late-commit, extended-row and missing-server-time tests pass there, because the old code downloaded everything, but fail when the overlap or the server clock is taken out. The five focus tests for new behaviour fail on the old rule, and the SQL cases fail without the new migration. The other three focus tests guard behaviour that stays the same, so they pass on both.
- `a device that never ended the shared session cannot take it over` passes unchanged.
- **Totals:** Flutter 615 passed, 0 failed, 1 skipped (the live cloud test, which needs hosted accounts). SQL 11 of 11 files passed. Browser extension, site and tool tests 68 passed.

### Checks

| Check | Command | Result |
| --- | --- | --- |
| Static analysis | `flutter analyze` | No issues |
| All app tests | `flutter test` | 615 passed, 1 skipped |
| All migrations and SQL tests, local Postgres 16 | `psql` with each file from verify.yml | 11 of 11 passed |
| Extension, site and tool tests | `node --test` | 68 passed |
| Paging on real Postgres | 60,000 rows with nearly equal times | Every row exactly once; a sync with nothing new uses the index |
| CI on the last code commit | Verify and build | Passed |

### Files changed
- `lib/data/cloud_sync.dart` - downloads only changed usage and keeps the server time.
- `lib/data/shared_state.dart` - the end time is part of the mutation id (first run).
- `supabase/migrations/202612250001_usage_updated_at.sql` - records when a usage row changed (first run).
- `supabase/migrations/202612250002_finished_focus.sql` - the new rule for finished sessions.
- `test/cloud_sync_test.dart` - fake server with its own clock, and the new tests.
- `test/sql/shared_state.sql` - the new rule in the database.
- `test/sql/usage_updated_at.sql` - test of the change time (first run).
- `.github/workflows/verify.yml` - runs that SQL test (first run).
- `docs/shared-sync.md` - when a session may be replaced.

### Check it yourself
After applying the migrations, with a build of this branch on two devices:
1. Use an app on the phone for a minute, then open Activity on the PC. The usage appears after the next syncs.
2. Leave both running for a few minutes, then look at the API requests in Supabase. Requests for `usage_intervals` ask by `updated_at`, and those from an idle account return no rows.
3. Let a short focus session run out and start a break at once. The break stays, without the notice "Focus changed on another device".
4. Put the phone offline, run and finish a short session on the PC, start one on the phone, then reconnect. The phone keeps its session and the PC shows it.
5. Start a session on one device and try to start another on the second while it runs. The running one still wins.

### Not verified & risks
**Deployment order**
1. Apply `202612250001_usage_updated_at.sql`, then `202612250002_finished_focus.sql`, to the hosted project. Installed app versions keep working, and get the finished-session fix at once.
2. Merge to `main`. The live cloud test runs there, and would fail if the first migration is missing.
3. Release the app.

**If the app is released before the migrations**
- The first sync works. Every later sync then stops with an error at the usage download, because the server has no change time yet.
- Rules, timer, settings and this device's own uploads still go through. Usage, AI passes and study periods from other devices stop arriving, and the app retries more slowly, up to every 5 minutes.
- It recovers by itself once the migration is applied, and nothing is lost. Each affected device then downloads the account's whole usage history once, because the migration marks all existing rows as changed.
- The release workflow has a check that every migration is applied, which should prevent this.

**Not verified**
- Nothing ran against the hosted project or on real devices, so the drop in traffic there is not measured.
- The filter for the second and later pages was tested against the fake server, and its logic on real Postgres, but not through a real Supabase API.

**Remaining risks**
- An upload that takes more than two minutes to commit on the server could be missed by other devices.
- Usage from an earlier day can now arrive up to an hour before the AI pass or study period that belongs to it, since those keep their hourly window. Today's are fetched every sync.

### Decisions & assumptions
- The cursor is saved at the very end of a sync, so a failure after the usage download also leaves it in place. The rows are then downloaded again, which is harmless.
- The one full download counts its 7 days from the server's day when the device's clock is ahead. Otherwise a fast clock could skip rows that are never asked for again.
- The fake server now stores uploaded usage itself, so two older tests no longer copy it by hand.
- Suggestion, not done: the same change-based download for AI passes and study periods.

### Links
- Branch: https://github.com/danarrigo/grindset/tree/fix/sync-traffic-and-lost-sessions
- Last code commit: https://github.com/danarrigo/grindset/commit/2809c490361238eec938522a79a136a4078d2220
- App code: https://github.com/danarrigo/grindset/blob/2809c490361238eec938522a79a136a4078d2220/lib/data/cloud_sync.dart
- New migration: https://github.com/danarrigo/grindset/blob/2809c490361238eec938522a79a136a4078d2220/supabase/migrations/202612250002_finished_focus.sql
- CI on that commit, passed: https://github.com/danarrigo/grindset/actions/runs/51757816625

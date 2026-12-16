## ✅ Proof
**Verification level:** 3 High risk - a database migration plus a change to an account setting that every device syncs.

### Tasks
| Task | Result |
|---|---|
| 1. Migration: the server records when earned time was turned on | ✅ Done |
| 2. Database tests for when that time is set, kept, cleared and moved | ✅ Done |
| 3. The saved setting remembers the turn-on time; older saved settings still load | ✅ Done |
| 4. Sync never sends the time and takes the server's time on the next sync | ✅ Done |
| 5. Earned-time balance counts app use only from the turn-on time (or the start of the day, whichever is later) | ✅ Done |
| 6. App tests for all of the above | ✅ Done |

### Tests
- Use of a blocked app before earned time was turned on no longer counts against earned minutes. Use after it does, including use that started just before and ran past the turn-on time (only the part after counts) — ✅ passing
- Right after turning it on with heavy earlier use, the Focus page says "focus 5 more min to earn 1" instead of a large debt — ✅ passing
- Focus done earlier in the day still earns minutes — ✅ passing
- A rule's own daily limit still counts the whole day, unchanged — ✅ passing
- Turned on yesterday: all of today counts — ✅ passing
- No turn-on time saved (older settings, or accounts from before this change): all of today counts, as before — ✅ passing
- A turn-on time that arrives from another device moves what counts — ✅ passing
- Turning on sets the time, changing the rate keeps it, turning off clears it, and it survives an app restart — ✅ passing
- Saved settings in the old format, with a valid time, and with a broken time all load; broken or missing values fall back as before — ✅ passing
- Sync: the app never sends the turn-on time; the next sync takes the server's time; a newly joining device takes it; a rate change keeps it; off and on again gives every device the new time; a server row with no time means "all day" — ✅ passing
- Database: turning on sets the time; a rate change, a full re-save while on, or a client trying to set its own time all keep it; turning off clears it; on again moves it forward; a new row that is off has none; a new row that is on gets the server's time; owner-only access still holds — ✅ passing
- All existing earned-time, sync and other tests — ✅ passing
- New tests added: 6 in the earned-time tests, 1 in the sync tests, plus the new database checks above
- Totals: 308 passed, 0 failed, 1 skipped (the skip already existed on main)

### Checks
| Check | Command | Result |
|---|---|---|
| Static analysis | `flutter analyze` (Flutter 3.47.9) | ✅ No issues |
| Unit and widget tests | `flutter test` | ✅ 308 passed, 1 skipped |
| Database replay as CI does it (local Postgres 16) | bootstrap, every migration in order, then every `test/sql` file from verify.yml | ✅ All 7 check files passed, on a fresh database |
| Database test fails without the new trigger | ran the earned-time SQL test with the trigger removed | ✅ Fails as expected |
| CI "Verify and build" | GitHub Actions on push | ✅ Success: checks, database, Android, Windows, website, release plan. Signed Android and publish were skipped, as they are for every non-main branch |

### Files changed
- `supabase/migrations/202612160001_earned_time_enabled_at.sql` — adds the nullable turn-on time column and a trigger that sets it on turning on, keeps it while on, and clears it when off
- `test/sql/earned_time.sql` — database checks for the new column
- `lib/core/earned_balance.dart` — the setting holds an optional turn-on time; reading and writing it, old format still accepted
- `lib/app_controller.dart` — keeps the turn-on time, sets/keeps/clears it when the setting changes, and counts used minutes only from it
- `lib/data/cloud_sync.dart` — takes the server's turn-on time when adopting the account's setting (nothing new is sent)
- `test/earned_time_test.dart` — new accounting and setting tests
- `test/cloud_sync_test.dart` — the fake server now acts like the real trigger; new sync test

### Check it yourself
1. Check out `fix/earned-time-start` and run `flutter test test/earned_time_test.dart test/cloud_sync_test.dart`.
2. For the database: start a Postgres 16, run `test/sql/bootstrap.sql`, every file in `supabase/migrations/` in name order, then `test/sql/earned_time.sql`. It should print "Earned time checks passed."
3. In the app (after the migration is applied to a Supabase project you test with): turn earned time off, use a blocked app for a while, turn earned time back on. The Focus page should say "focus 5 more min to earn 1" (at the default rate), not a large number.

### Not verified & risks
- **Deploy order:** the migration must be applied to the hosted Supabase project before an app release that has this change. If the app ships first, the server row has no turn-on time, so on each sync the device replaces its own time with "none" and counts the whole day again — the old behaviour, no crash, no data loss. The migration was not applied anywhere, as asked.
- **Older app versions:** they send only on/off and the rate. The trigger sets the time for them, and they ignore the extra column when reading. Checked in the database test with an upsert like the app's. Older apps keep counting the whole day themselves.
- **Offline devices:** a device that turns earned time on while offline counts from its own clock until it syncs. Once it uploads, the server records the upload time instead, which is later, so after the next sync slightly less use counts. This never makes the balance stricter.
- **Short gap after a change:** the device that made the change uses its own time until its next sync, then takes the server's. The two differ only by the clock gap and upload delay.
- **Clock differences:** the server's time is compared with this device's clock. A server ahead of the device ignores a few seconds of use; a turn-on time "in the future" just counts nothing until then.
- **Existing rows:** not backfilled. An account that is already on keeps counting the whole day until earned time is turned off and on again.
- Not tested on a real device or against the hosted Supabase project.

### Decisions & assumptions
- **The server ignores any turn-on time a client sends.** On insert or update it always decides the value itself, so no app version can set it. The brief said "inserted with no enabled_at"; I read "the server owns it" as covering a supplied value too. Grants stay as they were: the new column is readable by the owner like the rest, and writing it has no effect.
- **The server clears the time when earned time is turned off,** to match the app clearing it locally. The brief did not say what the server should do on turning off.
- **The time is taken on the sync after an upload, not during it.** That matches "the next sync must pick it up" and leaves the upload request unchanged.
- **A broken saved turn-on time is treated as "none"** (count the whole day), and the rest of the setting is kept instead of being reset to defaults.
- The used-minutes cache also checks the turn-on time, in addition to being cleared when the setting reloads.
- `dart format` would reflow several unrelated files and tests. I left them as they were; formatting the whole repo could be done separately.

### Links
- Branch: https://github.com/danarrigo/grindset/tree/fix/earned-time-start
- Commit: https://github.com/danarrigo/grindset/commit/53985cacc268e146ceb2e130a4937278ad5d4d0b
- Migration: https://github.com/danarrigo/grindset/blob/53985cacc268e146ceb2e130a4937278ad5d4d0b/supabase/migrations/202612160001_earned_time_enabled_at.sql
- PR: none (to be opened from your own account)
- CI: ✅ success — https://github.com/danarrigo/grindset/actions/runs/49722920274

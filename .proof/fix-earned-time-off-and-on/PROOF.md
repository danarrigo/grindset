## ✅ Proof

**Verification level:** 3 High risk - a database migration, and shared code that decides blocking on several devices

### Tasks
| Task | Result |
|---|---|
| Server: one new migration in one transaction; no existing migration edited | ✅ Done |
| Server: turning it off remembers when, and the start it had; "the whole day" differs from "nothing remembered" | ✅ Done |
| Server: on again the same account day restores the start; on a later day it starts now; a missing or unknown timezone means UTC | ✅ Done |
| Server: repeated off and on, saving while off and rate changes lose nothing | ✅ Done |
| Server: apps cannot set the start or the remembered values; a new row that is on starts now | ✅ Done |
| Server: access rules unchanged, function closed to apps, no raised privileges | ✅ Done |
| Released app versions keep syncing and get the start from the server | ⚠️ Partial - one case remains, see the first risk |
| Device: the same rule offline and without an account, also after a restart | ✅ Done |
| Off on one device, on again on another: no refund on either | ✅ Done |
| Off and on again before any sync: the same minutes before and after | ✅ Done |
| Works against a server without the migration | ✅ Done - but that server still refunds after a sync |
| Wrong clock, unreadable saved data and device reset handled | ✅ Done |
| Time used while it was off counts once it is on again that day | ✅ Done |
| Strict mode and the unlock pause allow exactly what they did | ✅ Done - that code is untouched |
| Correct sentences in the README and docs that became false | ✅ Done - searched, none became false, nothing changed |

### Tests
- Off and on twice with strict mode on: 1 minute left stays 1 minute - ✅ passing
- Midnight in Jakarta, on the device, in the simulated server and in the real database - ✅ passing
- A restart in between, a clock set wrong, and eight kinds of unreadable saved data - ✅ passing
- Two devices with the simulated server, which follows the new rule, and once the old one - ✅ passing
- Database: Jakarta, New York, a missing timezone, four unreadable ones, and another user's timezone not being used - ✅ passing
- New tests added: 21 app tests and a much longer database test. On the old app code 12 of the 21 failed, and so did the updated test for the server's start. The database test failed on the old database rule. The other 9 pass on both: the eight unreadable-data cases, and one where the second device hears of it only after midnight. They guard against mistakes in the new code.
- Totals: 813 passed, 0 failed, 1 skipped (the live cloud test, which needs hosted accounts)

### Checks
| Check | Command | Result |
|---|---|---|
| Code analysis | `flutter analyze` | ✅ No issues |
| All app tests | `flutter test` | ✅ 813 passed, 1 skipped |
| Database job on Postgres 16 | bootstrap, all migrations in order, all 12 SQL tests | ✅ All passed |
| Extension, site and tool tests | `node --test ...` | ✅ 76 passed |
| Native address test | `g++ ...` | ✅ Passed |
| CI "Verify and build" on the code commit | GitHub Actions | ✅ Success, including the Android and Windows builds |

### Files changed
- `supabase/migrations/202612290001_earned_time_kept_start.sql` - the server remembers and restores the start
- `lib/core/earned_balance.dart` - the same rule for the device, and how it is saved
- `lib/app_controller.dart` - turning earned time off and on uses that rule
- `lib/data/cloud_sync.dart` - takes the remembered values from the server, and keeps the whole day for an account that never saved the setting
- `test/sql/earned_time.sql` - database checks for the new rule
- `test/earned_time_test.dart` - device tests; two older tests now turn it off a day earlier
- `test/cloud_sync_test.dart` - the simulated server follows the new rule; two-device tests; one older test updated

### Check it yourself
1. On a test build, focus until you have a few minutes, then use most of them in an app that a blocking rule covers.
2. Turn earned time off and on again in Settings. The minutes left should be the same as before.
3. Turn it off before midnight and on after midnight. The count should start from when you turned it on.

### Not verified & risks
- The migration is not applied to the hosted project, and nothing was tried there. Until it is applied, a sync after off and on still refunds minutes. Apply it before the release.
- **Older app versions:** in an account that never saved the earned time setting, an older app that turns it off and on before it syncs still gets a refund, because the server only sees a new row that is on.
- The live cloud test did not run; it runs only on main. It does not touch earned time, so it needed no change.
- The Android and Windows apps were built by CI but not used by hand.

### Decisions & assumptions
- **Please check this one:** a new row that arrives turned off remembers "the whole day". Accounts that never changed the setting have no row and have earned time on all day, so otherwise their first off and on would refund everything. This changed one more old database check than the last one you named: it expected a new start after "new row off, then on". The cost: if earned time was turned off days ago without an account, turning it on the day you sign in counts that whole day.
- For the same reason, a device that has synced before sends "off" and then "on" when the account has no row yet. Another device that syncs between the two briefly sees it off. This also stops a first rate change from refunding minutes.
- The server counts "turned off" from when the change reaches it. If you turn it off offline yesterday and sync today, turning it on today restores the older start.
- Midnight follows the account timezone at the moment earned time is turned on.
- The device reads the remembered values from the server's row, and uses its own memory when the server has none.
- Other ways to regain minutes, not changed: signing in to a new account starts the count now, and changing the timezone moves midnight (strict mode can refuse that only while locked or out of minutes).
- This changes shared behavior, so under AGENTS.md its release is a minor version.

### Links
- Branch: `fix/earned-time-off-and-on`
- Commit: `d04fc5f` (the code; the commits after it only add and remove this proof)
- CI: success - https://github.com/danarrigo/grindset/actions/runs/52551577213

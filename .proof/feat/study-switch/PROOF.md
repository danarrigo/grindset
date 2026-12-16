## ✅ Proof
**Verification level:** 3 High risk - new table and migration, account-wide sync, changes to the blocking and earned-time core, and Android native code.

### Tasks
| Task | Result |
|---|---|
| 1. Which app: only a blocking rule's app in front (Windows: the last real app); Grindset, the shell/taskbar/search, the Android shade/launcher and lock screens never count | ✅ Done |
| 2. On/off: ends when turned off, when another real app comes to the front, at the end of the account day, or after a restart at the last time the app was seen in front; the running period is saved on the device | ✅ Done |
| 3. Android notification button ("Studying: <app>" / "Done studying" / none), "Stop tracking" kept, tap goes native -> Dart, Dart tells native what to show, immutable PendingIntent | ✅ Done |
| 4. Windows tray item above "Open Grindset", for the last real app; opening the tray ends nothing | ✅ Done |
| 5. Study time left out of earned minutes and rule daily limits, only for that app on that device; running period counts until now; AI pass daily-limit behavior unchanged | ✅ Done |
| 6. Never unblocks: not offered while the app is blocked; starting it opens nothing; allowed in strict mode | ✅ Done |
| 6b. Takes effect at once for the balance, the notification and the tray | ✅ Done |
| 7. Sync: new `study_periods` table (owner-only, source check, device link, end after start, at most 25 hours, insert-only, removed devices can't add); ended periods upload, others' download; stored and pruned like AI passes | ✅ Done |
| 8. Tests: Dart and SQL, new SQL file added to CI | ✅ Done |

### Tests
- Study time on that device and app is left out of the daily limit, and other devices' or apps' study is not — ✅ passing
- Earned minutes skip study time on that device and app only — ✅ passing
- A running period counts until now — ✅ passing
- AI pass time still counts toward daily limits (unchanged), while study time doesn't — ✅ passing
- Windows: turning it on and off records one period for the app in front — ✅ passing
- Windows: the shell, Grindset, Windows search and a lock screen don't end it; another app does, at the last time the studied app was seen — ✅ passing
- Windows: the tray offers the last real app while the shell is in front, and opening the tray ends nothing — ✅ passing
- Windows: while studying, time stops counting against earned minutes from the moment it's turned on, and counts again once it's off — ✅ passing
- A period ends with its account day — ✅ passing
- After a crash/restart, a running period ends at the app's last sighting, never later; a broken saved period is dropped — ✅ passing
- Never offered for a blocked app (schedule, no earned minutes) and starting it opens nothing; apps outside blocking rules aren't offered; strict mode allows it — ✅ passing
- A website in a browser counts as the app (e.g. YouTube in Chrome) — ✅ passing
- Stored periods keep unsent ones and drop old sent ones, like AI passes — ✅ passing
- Android: the notification button follows the app in front, is sent over the channel once per change, taps start and end study, stale taps do nothing, home/shade don't end it, another app does, a blocked app isn't offered — ✅ passing
- Windows tray: the study item appears above "Open Grindset", a click asks for what it showed, and it can be removed — ✅ passing
- Sync: ended periods upload once (the running one and unsyncable ones stay local), another device downloads them and its earned minutes and daily limit leave the time out — ✅ passing
- SQL: only the owner can read or add, another account can't read or add, no update/delete, bad sources, zero/negative length and over 25 hours are rejected, unknown device rejected, account deletion removes rows, a removed device can't add or spoof another device — ✅ passing
- New tests added: 20 Dart tests (17 in a new study switch file, 1 Android, 1 tray, 1 sync), 1 new SQL test file, and 2 new checks in the device-removal SQL test
- Totals: 331 passed, 0 failed, 1 skipped (the skip is an existing test, not from this change)

### Checks
| Check | Command | Result |
|---|---|---|
| Lint / types | `flutter analyze` (Flutter 3.47.9) | ✅ No issues |
| Dart tests | `flutter test` | ✅ 331 passed, 1 skipped |
| Extension and site tests | `node --test extension/*.test.js test/site/*.test.mjs` | ✅ 14 passed |
| Database | local Postgres 16: bootstrap, every migration in order, then every SQL test listed in CI | ✅ all 8 pass |
| SQL test catches mistakes | temporarily granted delete, then loosened the length check | ✅ the new test failed both times, as it should |
| CI "Verify and build" (analyze, tests, SQL, both Android flavors incl. Kotlin, Windows build) | GitHub Actions | ✅ success |

### Files changed
- `lib/core/activity.dart` — new study period record; AI passes and study periods share one "time left out" shape; daily limits can leave study periods out
- `lib/app_controller.dart` — the switch: what it offers, start/end, auto-end, end of day, restart, and leaving study time out of earned minutes and daily limits
- `lib/data/local_store.dart` — stores ended study periods like AI passes (pruned the same way); included in data export
- `lib/data/cloud_sync.dart` — uploads ended periods and downloads the account's
- `lib/platform/native_tracker.dart` — tells Android what the study button shows; receives its taps
- `lib/platform/desktop_lifecycle.dart` — tray menu study item above "Open Grindset"
- `lib/main.dart` — wires the tray item to the switch on Windows
- `android/.../TrackingService.kt` — notification study button (immutable PendingIntent to the service)
- `android/.../TrackingRuntime.kt` — channel method to set the button, and passes taps to Dart
- `supabase/migrations/202612160002_study_periods.sql` — new `study_periods` table
- `test/sql/study_periods.sql`, `test/sql/revoke_device.sql`, `.github/workflows/verify.yml` — SQL checks, added to CI
- `test/study_switch_test.dart`, `test/android_tracking_test.dart`, `test/desktop_lifecycle_test.dart`, `test/cloud_sync_test.dart` — Dart tests

### Check it yourself
1. Apply the migration `202612160002_study_periods.sql` to the hosted Supabase project first (not done here).
2. Android: open a blocking rule's app (e.g. YouTube) with earned minutes left, pull down the shade: the Grindset notification shows "Studying: YouTube" next to "Stop tracking". Tap it: it changes to "Done studying" and the earned balance in the title stops going down while you watch.
3. Go to the home screen and back: still studying. Open another app: the button goes away and the period ends.
4. Windows: use a blocked app or site (e.g. YouTube in a browser), right-click the tray icon: "Studying: …" sits above "Open Grindset". Click it, keep using the app, open the tray again: it shows "Done studying".
5. Hit a daily limit or a schedule: the button/item disappears and the app stays blocked.
6. On a second device on the same account, after sync, the earned balance matches.

### Not verified & risks
- Not run on a real phone, emulator or Windows machine: the notification button and tray item were checked by unit tests and by CI compiling both apps, not seen live. No screenshots, as there is no in-app UI change.
- Deploy order: the migration must be on the hosted project before a release with this. Without the table, every sync on the new app fails (download asks for it), like AI passes did.
- Older app versions ignore study periods, so on a device still on an old version the shared earned balance won't match until it updates.
- Offline devices: periods sync when the device is next online; until then other devices count that time. The running period syncs only after it ends.
- Crash: a running period ends at the app's last saved sighting (saved at most every 10 seconds), so up to ~10 seconds of study can count normally. It never extends past that.
- Android needs the "display over other apps" permission to see the app in front; without it the button never appears (blocking doesn't work then either).
- The 80% daily-limit warning still counts study time, so it can warn about a limit that study time didn't use up (left as is: not asked for).

### Decisions & assumptions
- A website in a browser counts as "the app" on Windows when a rule covers it (e.g. YouTube in Chrome); a browser whose site isn't known yet ends nothing. Without this the switch would never be offered for YouTube on Windows.
- Turning it off, or auto-ending, ends the period at the last time the app was seen in front (about a second ago when in use), so time it wasn't in front is never excluded.
- Max length in the database is 25 hours, not 24, so a period on the day clocks go back still fits; the app always ends periods at the end of the account day.
- The strict-mode "locked while a daily limit is reached" check also leaves study time out, so it matches what is actually blocked.
- Windows shell list: explorer, shell/start menu/search hosts and the text input host. Android's own surfaces are already filtered natively.
- Suggested follow-ups: weekly-view study totals, and leaving study time out of the 80% limit warning.

### Links
- Branch: https://github.com/danarrigo/grindset/tree/feat/study-switch
- Commit: https://github.com/danarrigo/grindset/commit/f81a3d4423843c09ee1fa7089edbe4ba5a0632e5
- PR: none (to be opened from your account)
- CI: ✅ success — https://github.com/danarrigo/grindset/actions/runs/49739329367

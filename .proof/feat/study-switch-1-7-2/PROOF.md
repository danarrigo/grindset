## ✅ Proof
**Verification level:** 3 High risk - a migration adds a delete permission, deletions now sync across devices, and the change affects what counts against earned minutes and daily limits.

### Tasks
| Task | Status | Outcome |
|---|---|---|
| A1 Leaving the study app pauses | ✅ | Another app or site in front no longer ends study. `seen` stays at the last time the study app was in front, and coming back within the limit continues the same period (same id). |
| A2 5-minute away limit | ✅ | `studyAwayLimit` is now 5 minutes. It covers everything away from the study app: other apps and sites, Grindset, the shell or home screen, the lock screen. After that the period ends at `seen`. Day end still ends it at `seen`. An unknown browser site still ends nothing, as before. |
| A3 Other apps count while paused | ✅ | A test shows that 2 minutes in another rule app during a pause count against earned minutes, and that the study app's time after you come back is exempt from earned minutes and its daily limit. |
| A4 Switch offer while paused | ✅ | While paused with another usable rule app in front, the tray, the Android notification button and Ctrl+Alt+Shift+S offer "Studying: <that app>". Starting it first ends the paused period at its `seen`. With no rule app in front, or only a blocked one, the switch offers "Done studying". With the study app in front, it works as before. |
| A5 Restart | ⚠️ | After a restart, a saved period still ends at its `seen` once the app has been away more than 5 minutes (or the day has ended). If the restart comes within 5 minutes, the period continues instead. That was my reading of "(now with the 5-minute rule)". See Decisions. `active_study` is saved as before. |
| B1 Sessions list | ✅ | Activity → Today shows a "Sessions" button on rows whose app or site is counted by a blocking rule (the same rules as `_gatingRules`). It appears only when viewing "This device" or "All devices", and lists only this device's sessions for today: start–end and duration. Pieces less than 1 minute apart are merged. |
| B2 Mark as study | ✅ | Marking creates a `StudyPeriod` for this device and source covering the session. It is saved as pending and synced the same way as live periods. A fully covered session shows "Studied". A partly covered session can still be marked, and overlapping time is left out only once (tested). |
| B3 Today only | ✅ | Marking is clipped to the start of the account day and to now. It is also kept off the running period: it ends where the running period for that source started. Anything left empty, or for an app that isn't counted, is refused. |
| B4 Undo | ✅ | A session with this device's ended study periods from today has "Undo". The running period is never included. Undo deletes those periods locally and queues their ids. The next sync deletes them in Supabase, and other devices drop them on their next download. |
| B5 Recompute / unblock | ✅ | Marking or undoing reloads the periods, notifies listeners, starts a sync and asks for a foreground check. A test shows a daily-limit block lifts right after marking and comes back after undo. |
| B6 Migration | ✅ | Added `202612160003_study_periods_delete.sql` and extended the SQL test. Not applied to the hosted project. |
| C1 Android one-time tip | ✅ | The first time the switch offers a start on Android, a regular notification on its own channel ("Study switch") shows "Studying in <app>?" / "Tap Studying on the Grindset notification so it doesn't count." `study_tip_shown` is saved only when the notification was actually posted. The Windows tip is unchanged. |
| T Tests | ✅ | All the Dart, widget and SQL tests listed below are added and passing. |

### Tests
- **What's tested:**
  - Pause and resume on Windows and Android.
  - The 5-minute end with another app in front, and with the shell, Grindset or the lock screen in front.
  - Restart within 5 minutes and after 5 minutes.
  - Time in another app counting while paused, and the study app exempt after resuming.
  - The switch offer while paused: a rule app, no rule app, a blocked app, tray-open, the Android notification state and the Windows shortcut.
  - The session list: merging, today-only, only counted apps, this device only.
  - Marking: the right period, earned minutes and daily limit recomputed, "Studied", partial overlap and the overlapping-pass math.
  - Today/now/running-period bounds.
  - Undo: this device's periods from today only, and the removal queue.
  - Unblock and re-block through the refresh path.
  - The sync deletion, including a failed delete that is retried on the next sync, and another device dropping the period.
  - A local guard so that an undone id is never brought back by an upload or download.
  - Android tip: shown once, saved, not shown again after a restart, not saved when notifications are off (shown on the next start once they're on), not shown for a blocked app.
  - Widget test of the sessions dialog: Mark as study, Studied, Undo.
  - SQL tests for the new delete permission.
- **New tests:**
  - 17 in `test/study_switch_test.dart` (27 → 44), plus 6 existing ones changed from "another app ends it / 2 minutes" to the new behavior.
  - 1 in `test/cloud_sync_test.dart`.
  - 1 widget test with 2 goldens.
  - 1 existing Android tracking test changed: another app now pauses instead of ending.
  - SQL: 5 new checks.
- **Totals:** `flutter test` 362 passed, 1 skipped (the skip was already there), 0 failed. Node tests 14 passed. All 8 SQL test files passed on local PostgreSQL 16.
- **Mutation checks:**
  - Removing the download-side drop makes the cross-device sync test fail.
  - Removing the restrictive delete policy makes the SQL test fail with "A removed device removed a study period".

### UI changes
The Activity row gets a "Sessions" button next to Edit. Tapping it opens a dialog with the sessions (widget-test goldens, light theme, 390×844):

![Activity row with Sessions button](https://github.com/danarrigo/grindset/blob/11cbcc845203a4fc92a90744e53d28dbd5b4cb0b/.proof/feat/study-switch-1-7-2/activity-sessions-button.png?raw=true)

![Sessions dialog with Mark as study, Studied and Undo](https://github.com/danarrigo/grindset/blob/11cbcc845203a4fc92a90744e53d28dbd5b4cb0b/.proof/feat/study-switch-1-7-2/activity-study-sessions.png?raw=true)

### Checks
| Check | Command | Result |
|---|---|---|
| Analyzer | `flutter analyze` (Flutter 3.47.9) | No issues |
| Dart tests | `flutter test` | 362 passed, 1 skipped, 0 failed |
| Extension/site tests | `node --test extension/*.test.js test/site/*.test.mjs` | 14 passed |
| SQL tests | bootstrap + all migrations + 8 SQL test files on local Postgres 16 | All passed |
| CI "Verify and build" | push of `0b84190` | ✅ success: checks, android, windows, database, website, release-plan; Signed Android and publish skipped (no release) |

### Migration
`supabase/migrations/202612160003_study_periods_delete.sql`:
- Grants DELETE on `study_periods` to `authenticated`.
- Adds `owner_delete`: a user can delete only rows where `user_id = auth.uid()`.
- Adds the restrictive `active_device_delete`: `public.active_device(user_id, device_id)`. A delete works only while the period's device is in the account (not revoked) and the session isn't revoked, the same check `active_device_add` uses for inserts.
- `anon` gets nothing.

The SQL test checks:
- the owner can delete their own row
- another user deletes nothing
- a revoked device deletes nothing
- anon is refused
- UPDATE is still not granted

**Not applied to the hosted project.** The owner has to apply it before a release that ships undo. Until then, the server refuses the delete and the sync shows an error.

### Files changed
- `lib/app_controller.dart`: pause/resume, 5-minute limit, switch offer while paused, restart, `studySessions`, `markStudy`, `undoStudy`, Android tip.
- `lib/data/local_store.dart`: `deleteStudyPeriods`, the removed-id queue (`study_removed` setting), `keepRemoteStudyPeriods`, and a guard in `putStudyPeriods`.
- `lib/data/cloud_sync.dart`: removes queued ids in Supabase before uploading; the download drops synced periods the account no longer has.
- `lib/platform/completion_alerts.dart`: `showStudy` now also posts on Android (own channel) and returns false when Android blocks notifications.
- `lib/ui/home/activity_page.dart`: Sessions button and dialog.
- `supabase/migrations/202612160003_study_periods_delete.sql` (new).
- Tests: `test/study_switch_test.dart`, `test/cloud_sync_test.dart`, `test/android_tracking_test.dart`, `test/widget_test.dart`, `test/sql/study_periods.sql`, 2 new goldens.

### Check it yourself
First, apply the migration to the hosted project, or undo will fail to sync.

**Windows:**
1. Turn tracking on and open an app or site from a blocking rule. Press Ctrl+Alt+Shift+S: the toast says "Studying: <app>".
2. Switch to Notepad for 2 minutes, then come back. The tray still says "Done studying", and the Notepad time counts in Activity while the study app's doesn't.
3. Switch to another rule app. The tray item reads "Studying: <other app>", and choosing it moves study there.
4. Leave the study app for more than 5 minutes. Study ends, timed to when you left.
5. Activity → Today → Sessions on a rule app. Mark a session as study: the earned minutes and any daily-limit block update within a second. Then press Undo.

**Android:**
1. With notifications allowed, open a rule app for the first time after installing. A separate "Studying in <app>?" notification appears once and never again, even after restarting Grindset.
2. Tap "Studying" on the tracking notification, go to another rule app, and check that the button reads "Studying: <other app>".
3. Go home, wait more than 5 minutes, and study ends.
4. Mark a session in Activity, then Undo it. After the next sync, the other device's earned minutes count that time again.

### Not verified & risks
- **Not seen live:** I had no real Windows PC or Android phone. The tray, the toasts, the Android notification (its channel, how it looks, the permission check) and the AVD were not run. Everything was checked through unit and widget tests with fake platform channels.
- **Migration not applied:** I didn't apply it anywhere hosted. Until it is, undo deletes locally but the sync fails on the delete, and other devices keep the period.
- **Deletion propagation is a download-side diff:** a device drops synced periods (ending after the sync window start) that the account no longer returns. If another device deletes a row while this device is between pages of the download, a row could be dropped here for one sync and come back on the next.
- **Undo removes whole periods:** a live-switch period that spans two sessions (paused, then resumed) is removed for both when you undo either one.
- **Removed-id queue grows without the cloud:** the queue of removed ids only empties on a successful sync. On a device without a cloud account it keeps growing by one id per undo. It's tiny, but it's never cleaned up.
- **Shorter usage bars:** in Activity, rows with a Sessions button have a shorter usage bar than rows with only Edit/Limit, so those bars no longer line up exactly.
- **Notification calls:** the Android notification-permission check runs once per Grindset start while the tip hasn't been shown. That is one platform call, not a retry loop.

### Decisions & assumptions
- **A5 (ambiguous):** I read "keeps ending a dangling period at its `seen` (now with the 5-minute rule)" as: on restart, a period whose app was seen within the last 5 minutes on the same day is still running and continues; otherwise it ends at `seen`. If you meant "always end on restart", it's a one-line change in `_loadStudy` (call `_closeStudy` instead of `_endFinishedStudy`).
- **`siteUnknown`:** I removed the parameter. Since another app in front no longer ends anything, the flag had no effect left. An unknown browser site still doesn't refresh `seen` and ends nothing, as before.
- **A4:** "usable" means the switch's existing test, `restrictionForSource(source) == null`. A blocked rule app in front gives "Done studying" for the paused period. The Windows shortcut follows the same offer.
- **B1 sessions:** sessions are per exact source, so in All devices an app and its site get separate sessions. Only this device's usage is listed. The Sessions button shows only when there's at least one such session today.
- **Marking near a running period:** it is clipped only against a running period for the same source. A running period for another app doesn't exempt this one, so overlapping it is harmless.
- **Undo scope:** Undo removes this device's ended periods that overlap the session and end today. The running one is excluded.
- **Removed ids:** they are kept in the `study_removed` setting until the account deletion succeeds, so an upload or download in progress can't bring them back.
- **Android tip:** it is kept unshown, not retried every second, when notifications are off. It's tried again on the next Grindset start.

### Links
- Branch: https://github.com/danarrigo/grindset/tree/feat/study-switch-1-7-2
- Code commit: https://github.com/danarrigo/grindset/commit/0b84190a9c6a5650daf3cc6ee10049c1fb99b235
- CI "Verify and build" on `0b84190`: ✅ success: https://github.com/danarrigo/grindset/actions/runs/49775150332
- No PR opened (personal mode).

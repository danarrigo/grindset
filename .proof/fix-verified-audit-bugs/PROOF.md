## ✅ Proof

**Verification level:** 3 High risk - touches sync, session revocation, strict-mode enforcement, blocking on three platforms and SQL migrations.

### Tasks
| Task | Result |
|---|---|
| Marking past use as study is refused while no earned time is left (strict mode) | ✅ Done |
| A focus profile that would stop a rule gating earned time is refused under the earned lock; profiles that loosen nothing still apply | ✅ Done |
| A removed device notices on its next sync and signs out | ✅ Done |
| Retrying the unsent focus end no longer wipes the new session | ✅ Done |
| A running study period's later end survives an upload or download in progress | ✅ Done |
| Store (UWP) apps' sound and media are detected on the hosted app's own process | ✅ Done |
| Android split screen: a blocked app in either pane is blocked | ✅ Done |
| Android: an activity that opens another of its own class stays tracked | ✅ Done |
| Windows block cover shown but unfocused keeps retrying focus | ✅ Done (no behavior change needed, see decisions) |
| Windows block keeps pages mounted and covers open dialogs | ✅ Done |
| CI keeps manual-run build drafts; still cleans up after a release | ✅ Done |
| Extension: refresh after a failed heartbeat; failure count survives worker restarts; visible pages count; blocked page fixes | ✅ Done |
| Site footer opens the account pages with a full page load | ✅ Done |
| Windows website time is not counted across sleep | ✅ Done |
| Android dead-battery reboot does not count the time the phone was off | ✅ Done |
| Idle time no longer wraps to 49 days | ✅ Done |
| Playback info is checked for null | ✅ Done |
| A device takeover ends the replaced session | ✅ Done |
| A pass for another account is refused before it can reveal unused AI checks | ✅ Done |
| Tray cleanup on quit even if dismissing the block fails | ✅ Done |
| CI masks the derived release credential | ✅ Done |
| Unlock pause stops while the window is inactive | ✅ Done |

### Tests
- Flutter suite (sync, strict mode, blocking, widgets, desktop lifecycle, unlock pause, browser bridge) — ✅ passing
- Extension, site tooling and release tooling tests (`node --test`) — ✅ passing
- Site tests (vitest), typecheck and build — ✅ passing
- SQL tests on a local Postgres 16, all migrations applied in order, same files and order as CI — ✅ passing
- Android unit tests (both test files, 26 tests) — ✅ passing on the real code, run outside Gradle (see Not verified)
- New tests added (each was confirmed to fail on the old code):
  - Strict mode: study marking is refused with no earned time left and works again once a minute is earned. A profile that would stop a gating rule is refused, one that loosens nothing applies, and both apply once time is earned.
  - Sync: the fake server now refuses a revoked device's registration like the real trigger does, and the device still signs out. A refusal for any other reason stays an error. A lost answer to the unsent focus end is replayed, and the new session keeps running. A study period saved later during its upload keeps its later end and uploads it next.
  - Windows: a Store app sends its own process for media checks. Waking from two hours of sleep on the same site counts 10 seconds, not 2 hours.
  - Widget: an open dialog sits under the block screen, and the desktop shell is the same mounted element before, during and after the block.
  - Unlock pause stops while inactive and starts over from full when the window is back. Quitting removes the tray even when dismissing the block fails.
  - Android: activities opening their own class, split screen reporting every resumed app, a reboot without shutdown ending use at the last event, and a shutdown still ending use when it happens.
  - Extension: a failed heartbeat still refreshes and clears blocking when unpaired. Failed polls keep counting across a worker restart. A visible page counts while the address bar has focus. The blocked page draws nothing before its first answer and offers the site when Grindset can't be reached.
  - Site: footer account links are plain links.
  - CI tooling: cleanup only runs after a published release, and the credential is masked before use.
  - SQL: the takeover ends only the replaced session. A pass for another account gets the row-level security error. Clients cannot run the new trigger function.
- Totals: Flutter 433 passed, 0 failed, 1 skipped (already skipped before). Node 55 passed. Site 35 passed. SQL 10 of 10 files passed. Android 26 passed.

### Checks
| Check | Command | Result |
|---|---|---|
| Lint / analyze | `flutter analyze` | ✅ |
| Flutter tests | `flutter test` | ✅ |
| Extension and tooling tests | `node --test extension/*.test.js test/site/*.test.mjs test/tool/*.test.mjs` | ✅ |
| Site tests | `npm test` (in `site/`) | ✅ |
| Site typecheck | `npx tsc --noEmit` | ✅ |
| Site build | `npm run build` | ✅ |
| SQL | bootstrap, all migrations, then the 10 SQL test files with `psql` | ✅ |
| Android unit tests | JUnit via standalone kotlinc on the extracted code | ✅ |
| CI | Verify and build on the branch (Windows native build, Android APK build, database, website, checks) | ✅ |

### Files changed
- `lib/app_controller.dart` — earned lock on study marking and on loosening focus profiles; a new site interval after the app interval restarts; passes the media process.
- `lib/data/cloud_sync.dart` — a refused registration reads the device's own row and signs out if it was removed.
- `lib/data/shared_state.dart` — stable mutation id for the unsent focus end.
- `lib/data/local_store.dart` — study merges keep the later end and pending state.
- `lib/platform/native_tracker.dart` — carries and sends the hosted Store app's process for media checks.
- `lib/platform/desktop_lifecycle.dart` — tray cleanup in a finally block.
- `lib/ui/unlock_pause_dialog.dart` — also stops on inactive.
- `lib/app.dart` — the Windows block renders above all routes in its own navigator, and the pages stay mounted offstage.
- `windows/runner/activity_probe.cpp` — separate media pid, idle wraparound guard, null playback check.
- `windows/runner/restriction_window.cpp` — comment only, explaining the "shown but unfocused" retry.
- `android/.../AppBlocker.kt`, `UsageReader.kt` — shared resumed-activity tracker, every resumed app for blocking, dead-battery close.
- `supabase/migrations/202612210002_takeover_session_and_pass_owner.sql` — new migration: ends the replaced session and adds an early ownership check for passes.
- `extension/background.js`, `heartbeat.js`, `blocked.js` — the extension fixes.
- `site/components/chrome.tsx` — plain links for the two account pages.
- `.github/workflows/verify.yml` — cleanup condition and the mask.
- Tests: the files listed under Tests, plus new `extension/blocked.test.js`, `extension/heartbeat.test.js` and `site/tests/footer.test.tsx`.

### Check it yourself
1. On Windows, open a dialog (for example, a rule editor), then open a blocked app. The block screen covers the dialog. Press "Back to work": the dialog and the page you were on are still there.
2. On Android 10+, put a blocked app in one split-screen pane and an allowed app in the other. The block screen appears.
3. Remove a device from another device, then open Grindset on the removed one. It signs out on its next sync.
4. Apply the new migration to the hosted project before releasing (see risks).

### Not verified & risks
- Android unit tests could not run through Gradle: this sandbox cannot reach Google's Android download hosts, so neither the SDK nor the Android Gradle plugin could be fetched. Instead, I compiled the changed classes and both test files with a standalone Kotlin compiler against small stand-ins for the Android constants, and all 26 tests passed. CI's push build compiled the full Kotlin app (the Android job passed), but it only runs the Android unit tests on manual runs.
- Windows native code compiled and passed the startup test in CI, but it was not exercised with a real Store app, an elevated app or a sleep cycle.
- The hosted Supabase project does not have the new migration yet. It must be applied before a release that ships this.
- The same-class rule as specified (a stop only removes an activity whose last event was not a resume) means stop or destroy events now never remove an activity that is still resumed. If a device ever drops a pause event, that activity stays "in front" until its next pause or a reboot. Before #43, stops were not handled at all.
- Split screen now reports every resumed app. A stale resumed entry (a lost pause event) would now keep that app blocked, where before only the newest one counted. While the instant-blocking window event leads usage history (2 seconds), only that app is reported, as before.
- After a takeover, the replaced session can no longer even see the device row, so its writes now match no rows instead of raising an error. The takeover test was updated to accept either outcome.
- The blocked page offers "Open the site" after any failed refresh. If the failure is brief and rules are still in place, the click just lands on the block page again.
- No screenshots were taken: the UI changes are layering and state, covered by the widget test.

### Decisions & assumptions
- Windows cover while unfocused: no native behavior change. The controller re-presents the block every 1-second tick while the blocked app stays in front, and each present retries minimizing and taking focus. An existing test already shows a second present on the next tick. I added a comment so nobody turns "shown" into "refused".
- Takeover session deletion: `guard_device()` runs as the signed-in user and cannot delete Auth sessions. Making it security-definer would break its own role check. So guard_device is unchanged, and a new security-definer AFTER UPDATE trigger deletes the replaced session, the way `revoke_device` does. Clients cannot call a trigger function. It fires only when a live row's session changes.
- The pass ownership check applies only to client roles (signed-in or anonymous), so server-side inserts work as before.
- Block screen: it lives in its own navigator above the app's navigator (via `MaterialApp.builder`), so the AI-pass dialog opens above the block. A plain root overlay would have hidden that dialog under the block.
- The focus-end mutation id is a UUID v5 of the ended session id and the base revision.
- Android: the event handling moved into small shared classes so both readers use one rule and it can be tested.
- No version bump or release notes, as asked. Per AGENTS.md this is a minor release, and all devices should update together.

### Links
- Branch: `fix/verified-audit-bugs`
- Commit: `678322a` (code, CI-tested)
- PR: not opened (personal mode)
- CI: ✅ success — https://github.com/danarrigo/grindset/actions/runs/50789162659

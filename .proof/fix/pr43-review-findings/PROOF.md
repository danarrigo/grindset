## ✅ Proof

**Verification level:** 3 - High risk: browser pairing auth, strict-mode enforcement, the Windows installer and the release pipeline.

### Tasks
| Task | Result |
|---|---|
| 1. Browsers paired before the upgrade keep working with the old shared token after another browser pairs; a browser with its own token can't use the old one; Disconnect still unpairs everyone | ✅ Done |
| 2. Strict mode no longer blocks a focused browser on a new-tab, blocked, PDF or `chrome://` page; a background window still can't vouch; older extensions keep today's rule | ✅ Done |
| 3. Vivaldi removed from the supported browsers (it now gets "Grindset can't check websites in this browser") | ✅ Done |
| 4. Store (UWP) apps can be blocked and tracked again | ✅ Done |
| 5. The installer can update or uninstall a running Grindset | ✅ Done |
| 6. Clicking the address bar or pressing Ctrl+L no longer hides the site | ✅ Done |
| 7. Android: only the single front app counts as active, in both blocking and usage (as on `main`) | ✅ Done |
| 8. Android: an orphaned block screen closes at its last-seen time, not at "now" | ✅ Done |
| 9. Applying a focus profile recomputes earned-time gating | ✅ Done |
| 10. A failed release can be recovered with "Re-run failed jobs" | ✅ Done |

### Tests
- An old browser on the shared token keeps working after a different browser pairs; the newly paired browser can't use the shared token and the old one can't use the new token; after Disconnect both fail — ✅ passing
- A focused browser window on a page with no website counts as "extension present"; a background window does not; an older extension without the new field falls back to today's rule; a wrong type for the field is refused — ✅ passing
- The extension sends `windowFocused` on a new-tab page, on its own blocked page, on a normal page, and false for a background window; its 30-second alarm now also sends a heartbeat — ✅ passing
- Vivaldi is detected as Chrome by the extension; the app does not accept "vivaldi" and does not list it as supported — ✅ passing
- A Store app is named after the hosted app but keeps the frame-host process id; the lock screen is never "in front" — ✅ passing
- Moving a track-only rule into a profile makes it gate earned time; moving a rule with no limit or schedule out stops gating; the result matches what saving the rule would give — ✅ passing
- The release workflow uses per-run draft names everywhere, and only cleans up after a successful publish — ✅ passing
- New tests added: 3 in `test/browser_bridge_test.dart`, 4 in the new `test/windows_foreground_test.dart`, 1 in `test/focus_profiles_test.dart`, 1 in `extension/background.test.js`; updated assertions in `test/audit_hardening_test.dart` and `test/site/release_tooling.test.mjs`
- Totals: Flutter 398 passed, 1 failed, 1 skipped. Node (extension + release tooling) 26 passed, 0 failed.
- ❌ The 1 Flutter failure is `widget_test.dart: starter suggestions respect existing custom and alias rules`. It already fails on `fix/release-version-naming` without these changes, both locally and in the PR's own CI, and is outside these 10 items. It expects a saved rule without the `earned_block` field that PR #43 added. I didn't touch it.

### Checks
| Check | Command | Result |
|---|---|---|
| Static analysis | `flutter analyze` | ✅ No issues |
| Dart tests | `flutter test` | ❌ 398 passed, 1 failed (existing failure, see above), 1 skipped |
| Extension + release tooling tests | `node --test extension/*.test.js test/site/*.test.mjs` | ✅ 26/26 |
| Formatting | `dart format` | Not enforced by CI. Only the new test file was fully formatted; my hunks in existing files follow the formatter, but existing unformatted PR code was left alone |
| CI: checks | GitHub Actions | ❌ Same existing widget test (398 passed, 1 failed); the Node step was skipped because of it (I ran it locally) |
| CI: windows (C++ build, Inno Setup installer build, installer + installed app test) | GitHub Actions | ✅ |
| CI: android (Kotlin build, sideload + Play editions) | GitHub Actions | ✅ |
| CI: website, database, release-plan | GitHub Actions | ✅ |

### Files changed
- `lib/platform/browser_bridge.dart` — accepts the shared token from origins with no token of their own; accepts and uses `windowFocused`; drops Vivaldi
- `extension/background.js` — sends `windowFocused`; drops the Vivaldi branch; the 30 s alarm also sends a heartbeat
- `lib/platform/native_tracker.dart` — Store apps keep the frame-host pid with the hosted app's name (the choice is a small testable function)
- `windows/runner/restriction_window.cpp` — the block screen accepts the ApplicationFrameHost window when it hosts the tracked app
- `packaging/windows/grindset.iss` — removed `AppMutex=`; `StopGrindset` still uses the mutex name to wait for exit
- `windows/runner/activity_probe.cpp` — while the address bar has focus, returns the last site read before it got focus
- `android/.../AppBlocker.kt` — only the front package is active; the active block stores a last-seen time, refreshed every 30 s; orphans close at last-seen (an old two-part value is capped at start + 30 s)
- `android/.../UsageReader.kt` — back to a single foreground interval as on `main`, keeping the PR's other fixes
- `lib/app_controller.dart` — `applyFocusProfile` sets earned-time gating from focus, daily limit or schedule
- `.github/workflows/verify.yml`, `.github/workflows/android-release.yml` — draft tags are `ci-<run_id>-<part>` again; cleanup only after a successful publish (or on manual runs)
- Tests: `test/browser_bridge_test.dart`, `test/windows_foreground_test.dart` (new), `test/focus_profiles_test.dart`, `test/audit_hardening_test.dart`, `extension/background.test.js`, `test/site/release_tooling.test.mjs`

### Check it yourself
1. Browser pairing (Windows): with a browser paired on an older version, pair a second browser. The first browser should keep blocking. After "Disconnect" in Settings, both should ask to pair again.
2. Strict mode: lock strict mode with a blocked site, open a new tab in Chrome and wait over a minute. The browser should stay usable. Click another app's window in front and leave Chrome in the background, then switch back: it should still be usable once the extension reports.
3. Vivaldi with strict mode locked: you should see "Grindset can't check websites in this browser…".
4. Store app: block a Store app (for example Spotify from the Microsoft Store, or Calculator). Opening it should show the block screen.
5. Installer: with strict mode locked and Grindset running, run the new installer, including once with `/VERYSILENT`. It should close Grindset, install, and strict mode should start Grindset again.
6. Address bar: in a browser without the extension, open a blocked site and click the address bar or press Ctrl+L. The site should stay blocked and keep counting.
7. Android: open a restricted app, go to Recents, then open an allowed app. The block screen should not appear over the launcher or the allowed app, and usage should not overlap.
8. Android: while a block screen is up, force-stop Grindset, use the phone for a while, then reopen Grindset. That app's usage should only lose the time the block screen was really up (within about 30 s).
9. Profiles: make a rule with no limit and not blocked during focus, then add it to a profile and apply it. With no earned time left, it should be blocked.
10. Release: on a real release, if `publish` fails, the `ci-<run>-signed/-windows` drafts should stay, and "Re-run failed jobs" should publish and then clean them up.

### Not verified & risks
- The installer change (5) and the address-bar change (6) have no automated tests. CI built the installer and ran its install test, but nobody ran an update over a running, strict-locked Grindset.
- The Store app fix (4) compiled in CI, but it was not run against a real Store app.
- Android changes (7, 8) are covered by the CI build only; there is no Kotlin test setup, as instructed. `orphanedPeriod` is a small pure function, ready for a test if one is set up later.
- The release workflow change (10) is only checked by the text-level test. A real failed-publish re-run has not happened.
- Item 9: a profile now changes `earned_block` locally without queuing it to sync (as before for `focus_block`). Another device keeps the old shared value until the rule is next saved, and a later sync of that rule can bring the shared value back.
- Item 2: an orphan risk remains if the browser's 30 s alarm fires late. Strict mode's 40 s staleness check leaves about 10 s of slack before a new-tab page would be treated as missing the extension.
- A block screen that vanishes can still subtract up to 30 s of real use, because last-seen refreshes every 30 s.

### Decisions & assumptions
- Item 2: I also made the extension's 30 s alarm send a heartbeat. Without it, a new-tab or blocked page with no tab events goes stale after the PR's 40 s check and the browser gets blocked anyway. `windowFocused` is true whenever the window is focused, even with the screen locked (it only says the extension is alive).
- Item 4: I kept the frame-host pid in Dart and made the block screen accept a frame host that hosts the app. Reason: the native activity check also compares this pid with the foreground owner, so the hosted app's pid had stopped tracking Store apps too. Protected apps such as Settings stay unblockable.
- Item 3: the Chromium list in `activity_probe.cpp` still names `vivaldi.exe`. That list is for reading the address bar, not a claim of extension support, so I left it. No site, doc or UI text listed Vivaldi.
- Item 7: `closed` is cleared only when that app is in front again, as on `main`. Kept from the PR: locking, the stopped/destroyed event handling, the `blockEnd <= blockStart` guard, and the `detectAll` API (now returning at most one app).
- Item 9: the PR's own test expected a rule moved out of a profile to keep gating; I changed it to match the brief.
- Item 10: the build jobs already delete an existing draft before creating it, which works with run-scoped tags, so I kept that instead of `--clobber`.
- No version bump, no release files, and PR #42 was not touched.

### Links
- Branch: `fix/pr43-review-findings` (stacked on `fix/release-version-naming`)
- Commit: `6dc080f` (last fix commit)
- CI: ❌ overall, only because of the existing widget test; windows ✅, android ✅, website ✅, database ✅ — https://github.com/danarrigo/grindset/actions/runs/50207527691

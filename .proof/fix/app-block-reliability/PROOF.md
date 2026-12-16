## ✅ Proof
**Verification level:** 2 Standard - behavior fix in the core Android blocking path across Kotlin and Dart; the change is small and targeted, so no reason to go higher.
### Tasks
| Task | Result |
|---|---|
| 1. An app that opens a new screen of the same kind stays "in front" (blocked, and its usage counted) | ✅ Done |
| 2. A block screen that failed to show is asked for again on the next check (Android only; Windows unchanged) | ✅ Done |
| 3. The foreground app is checked before the usage import, so a slow or failing import no longer delays or skips blocking | ✅ Done |
| Existing tests keep passing | ✅ Done |
### Tests
- All existing Android tracking tests, including the one that expects exactly one block-screen request after one refresh — ✅ passing
- Full Flutter test suite — ✅ passing
- New tests added (all three fail on the old code and pass with the fix):
  - A blocked app that stays in front across two checks gets a block-screen request on each check.
  - When the first block-screen request fails, the next check asks again and the app stays blocked.
  - When the usage import fails on its check, an app restricted by an all-day schedule rule is still blocked, and the block screen is requested.
- Totals: 304 passed, 0 failed, 1 skipped (the skip was already in the suite)
### Checks
| Check | Command | Result |
|---|---|---|
| Dependencies | `flutter pub get` (Flutter 3.47.9) | ✅ |
| Static analysis | `flutter analyze` | ✅ No issues |
| Tests | `flutter test` | ✅ 304 passed, 1 skipped |
| New tests fail without the fix | `flutter test test/android_tracking_test.dart` with the Dart change undone | ✅ 3 failed, as expected |
| Kotlin compile + both Android APK flavors, analyze, tests (CI) | GitHub Actions "Verify and build" | ✅ Success |
### Files changed
- `android/app/src/main/kotlin/app/grindset/AppBlocker.kt` — only a "paused" event takes an activity off the in-front list; a "stopped" event is ignored and no longer counts as a change.
- `android/app/src/main/kotlin/app/grindset/UsageReader.kt` — the same rule for usage history, so time in such apps is no longer undercounted.
- `lib/app_controller.dart` — the Android poll checks the foreground app before the usage import, and on Android the block screen is requested on every check while the app is restricted.
- `test/android_tracking_test.dart` — the three new tests above; the mock can now make a block-screen request fail.
### Check it yourself
1. On Android, add a rule that blocks an app that opens new screens of the same kind (for example, a feed app opening another post), open that app, and move between those screens: the block screen should stay up.
2. Run `flutter test test/android_tracking_test.dart`: all 12 tests should pass.
3. Open the CI run linked below and check that the "android" and "checks" jobs passed.
### Not verified & risks
- I could not build the Android APK in the sandbox because there is no Android SDK there. CI built both flavors, which compiles the Kotlin.
- I did not test on a real device or emulator. The Kotlin change has no unit tests, as the brief asked, and is checked only by compiling.
- Possible side effect: activities are now removed from the in-front list only on "paused". If a phone ever logs "stopped" without logging "paused" first, that activity could stay on the list until a newer one opens or the device restarts. On standard Android, "paused" always comes before "stopped".
- On Android the native block-screen call now runs every second while a blocked app is in front. Native code already ignores repeat calls for the screen that is showing, so this should cost almost nothing.
### Decisions & assumptions
- The retry applies only when the tracker is Android, so Windows still requests the block screen only when the blocked app changes or is entered.
- The import-failure test uses an all-day schedule rule, so it does not depend on usage data.
- `dart format` would reformat both changed Dart files, but they were already unformatted on main and CI does not check formatting, so I left formatting alone to keep the change small.
### Links
- Branch: https://github.com/danarrigo/grindset/tree/fix/app-block-reliability
- Commits: [Kotlin fix](https://github.com/danarrigo/grindset/commit/732684530df87ce64487298c3248d3ac529b4e60), [Dart fix + tests](https://github.com/danarrigo/grindset/commit/951ee7ef52bf0f2a1fe425389750373819ee57a8)
- PR: none (to be opened from your account)
- CI: ✅ success — https://github.com/danarrigo/grindset/actions/runs/49721989758 (run on commit https://github.com/danarrigo/grindset/commit/951ee7ef52bf0f2a1fe425389750373819ee57a8)

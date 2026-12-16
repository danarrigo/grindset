## ✅ Proof
**Verification level:** 3 High - it changes when study time stops being exempt from earned minutes and daily limits, the same risk as the feature itself.

### Tasks
| Task | Status |
|---|---|
| A running study period ends at its last seen time once its app or site has been out of front for more than 2 minutes, whatever is in front (home screen, lock screen, screen off, Grindset, shell, nothing). One named constant, `studyAwayLimit` | ✅ |
| The check runs on every refresh, even when nothing is in front, and before the earned title, notification and tray are updated | ✅ |
| Other behavior kept: another real app still ends it at once; the shade, tray menu and a short visit to Grindset (2 minutes or less) do not; turning it off, end of day and restart stay as they were | ✅ |
| Tests for the home screen or lock screen over and under 2 minutes, on both the Android and Windows paths | ✅ |

### Tests
- **Windows, over 2 minutes:** studying starts and the app is seen for 5 seconds. Then a lock screen, Grindset and the shell are in front for just over 2 minutes. The period ends at the 5-second mark and the saved period is cleared. Using the app 10 hours later counts against earned minutes as normal use (9 of 10 earned minutes left). Exactly 2 minutes away does not end it yet.
- **Windows, under 2 minutes:** a lock screen and Grindset are in front for less than 2 minutes, then the app comes back. The same period keeps running.
- **Android, over 2 minutes:** the home screen or a locked screen (no app reported) is in front for just over 2 minutes. The period ends at the last seen time, and the notification's button stops showing "Done studying" in that same refresh. Opening the app 10 hours later offers to start a new period, and 40 minutes of later use reaches the 30-minute daily limit.
- **Android, under 2 minutes:** the home screen is in front for under 2 minutes, then the app comes back. The same period keeps running and the button still shows "Done studying".
- New tests: 4, all in `test/study_switch_test.dart`. The file now has 21 tests and all pass. Both "over 2 minutes" tests fail without the fix.
- Full suite: 335 passed, 1 skipped (that test was skipped before this change), 0 failed.

### Checks
| Check | Command | Result |
|---|---|---|
| Static analysis (Flutter 3.47.9) | `flutter analyze` | No issues |
| Study switch tests | `flutter test test/study_switch_test.dart` | 21 passed |
| New tests fail without the fix | same file, with the code change stashed | the 2 "over 2 minutes" tests fail as expected |
| Full test suite | `flutter test` | 335 passed, 1 skipped |
| GitHub Actions "Verify and build" | push of `35aa049` | success (database, website, checks, android, windows, release-plan passed; Signed Android and publish skipped because this is not main) |

### Files changed
- `lib/app_controller.dart`: `_endStudyAtDayEnd` is renamed to `_endFinishedStudy`. It ends the period at its last seen time when the day is over or when its app has been away for more than `studyAwayLimit` (2 minutes). It already runs first on every refresh.
- `test/study_switch_test.dart`: 2 new Windows tests and a new Android group with 2 tests.

### Not verified & risks
- Not tried on a real phone or PC. Only the unit tests and CI were run.
- Now any gap of more than 2 minutes between refreshes ends a period, because the app could not be seen in front during the gap. If the OS pauses Grindset's 1-second timer for over 2 minutes while the study app stays in front (for example a sleeping PC, or Android stopping the app), the period ends at the last seen time. Study time after that counts as normal use until the switch is turned on again. This matches the requirement, but users may notice it.
- On Windows, if a browser's site stays unknown for more than 2 minutes (no extension and no address-bar host), a site study period now ends. Before, it kept running.

### Decisions & assumptions
- "More than 2 minutes" is strict: exactly 2 minutes away keeps the period, and one second more ends it.
- The check is part of the end-of-day check that already runs first on every refresh. So it runs whatever is in front, even when tracking access is missing, and it runs before the earned title, notification and tray are updated. When the app comes back after a long gap, the period is ended before its last seen time can move forward.
- The constant is public (`AppController.studyAwayLimit`) so it has one clear home. The tests use plain durations.

### Links
- Branch: https://github.com/danarrigo/grindset/tree/feat/study-switch
- Fix commit: https://github.com/danarrigo/grindset/commit/35aa04973226979b6c8770a5e9cc436e74afda59
- CI "Verify and build" on that commit: **success** - https://github.com/danarrigo/grindset/actions/runs/49742049233

## ✅ Proof

**Verification level:** 2 - small user-facing behavior change with tests.

### Tasks
| Task | Result |
|---|---|
| Notify "Study ended" when study ends on its own (away over 5 min, or day ended), on Windows and Android | ✅ Done |
| Windows text uses the shortcut when registered, the tray menu otherwise; Android says tap Studying | ✅ Done |
| No notice for manual end, tray item, shortcut, or starting study in another app | ✅ Done |
| No notice when the period is closed at startup | ✅ Done |
| One notice per period; a notification failure never breaks ending study | ✅ Done |
| Tests for these cases | ✅ Done |

### Tests
- Away timeout shows the notice once (Windows with shortcut, Windows without, Android) — ✅ passing
- End of the day shows it — ✅ passing
- Manual end, the shortcut (only its own "Done studying"), and starting study in another app show none — ✅ passing
- Closing at startup shows none — ✅ passing
- A failing notification doesn't stop study from ending — ✅ passing
- New tests added: 8 (7 Windows, 1 Android) in `test/study_switch_test.dart`
- Totals: 408 passed, 0 failed, 1 skipped

### Checks
| Check | Command | Result |
|---|---|---|
| Static analysis | `flutter analyze` | ✅ No issues |
| Tests | `flutter test` | ✅ All passed |
| CI | verify.yml run on the pushed commit | ✅ database, website, checks, release-plan, android, windows passed; release jobs skipped as expected |

### Files changed
- `lib/app_controller.dart` — `_endFinishedStudy` shows the notice after it closes a period (not at startup); new `_noteStudyEnded` builds the text and swallows errors.
- `test/study_switch_test.dart` — new tests; the fake alerts can now be made to fail.

### Check it yourself
1. Start Studying, then leave the app for over 5 minutes while Grindset runs.
2. A "Study ended" notification appears once, telling you to tap Studying / press the shortcut / use the tray menu.

### Not verified & risks
- Not run on a real Windows or Android device; only unit tests and CI.
- The notice appears when Grindset notices the timeout (next refresh), not at the exact 5-minute mark.

### Decisions & assumptions
- Notification is fire-and-forget so it can't delay ending study.
- Base baseline not separately run; nothing failed.

### Links
- Branch: `feat/study-ended-notice`
- Commit: `e393a4a`
- CI: passed — https://github.com/danarrigo/grindset/actions/runs/50214725870

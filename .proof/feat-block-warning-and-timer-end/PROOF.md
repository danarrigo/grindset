## ✅ Proof

**Verification level:** 2 Standard - several files and user-facing behavior on Windows and Android; nothing synced or stored in the cloud changes (the two new settings stay on the device).

### Tasks
| Task | Result |
|---|---|
| A notice 2 minutes before the app or site in front gets blocked, with the cause in the text | ✅ Done |
| The time left follows blocking: AI pass, study period, 15-minute break, strict mode, rules that only track, rules left out of the focus profile | ✅ Done |
| Once per approach, shared between apps that share earned minutes or a rule, again only after the time left goes back above 2 minutes | ✅ Done |
| Works for Windows apps, websites on Windows (extension or address bar) and Android (own high-importance channel, ID 4309) | ⚠️ Partial: built and tested with mocked OS channels; not seen on a real device |
| Settings > Notifications switch "Before an app is blocked", on by default, this device only, in the export | ✅ Done |
| Budget warnings unchanged | ✅ Done |
| Timer notifications on unless turned off | ✅ Done |
| Android asks once, on the first Lock in, when a permission is missing; never at launch | ✅ Done |
| "Focus done" notice with whole-session minutes and earned minutes, buttons Start break / Focus again; "Break over" with Lock in | ✅ Done |
| Buttons start the timer at once with the usual length; the notice itself opens Grindset (now also on Windows); an old notice during a session opens Grindset instead | ⚠️ Partial: logic tested; real button presses on Windows and Android not tried |
| Settings > General switch "Breaks between sessions"; with it off the Focus page, menu and notice offer only focus | ✅ Done |
| Weekly insights shows the week's focused time and each day's focus | ✅ Done |

### Tests
- Time-left helper: each cause and its text, rounding up to 2 or 1 minutes, earliest cause wins, AI pass, study period, break and break end, rules that only track, rules left out of a profile, a new day — ✅ passing
- Windows controller: once per approach, shared earned minutes across two apps, again after more focus, opening an app with under 2 minutes left, nothing for a blocked app, Grindset itself, tracking off or the setting off, no notice when a focus session starts, a site read from the address bar, Lock hours with a break and in strict mode, break end, AI pass end, a running study period — ✅ passing
- Android controller: a visible app near its daily limit warns; nothing while Android blocking is off — ✅ passing
- Notifications: block warning uses ID 4309 on its own high-importance channel and is skipped when notifications are off; timer notice titles, texts and buttons; a session with a pause counts as a whole; earned minutes only when earned time is on and a rule needs it; breaks off removes Start break and flipping it updates the waiting notice; button and notice presses in the Android and Windows response shapes; a press that started the app is heard once; old notices during a running or paused session start nothing; a saved "off" stays off; the permission question is asked once — ✅ passing
- Weekly insights: focus phases only, overlap counted once, split at midnight in the account timezone, running session up to now, shown for any selected device; the panel shows "Focused" or "Focused on all devices" and "2 hr 5 min focused" per day only on days with focus — ✅ passing
- Widget tests: breaks off on the Focus page and menu, a running break still shows and can be ended, both Settings switches, the Android permission dialog with Not now and Continue — ✅ passing
- Export includes both new settings — ✅ passing
- Existing tests updated on purpose: timer notifications now start on (3 tests checked the old default), titles changed from "Focus complete"/"Break complete" to "Focus done"/"Break over"
- Totals: 484 passed, 0 failed, 1 skipped (base branch: 449 passed, 1 skipped)

### UI changes
| Before | After |
|---|---|
| ![Settings, mobile](https://github.com/danarrigo/grindset/blob/a8c3f87e9e310841f93f05a2a6678695b1523bbb/.proof/feat-block-warning-and-timer-end/before-settings-mobile.png?raw=true) | ![Settings, mobile](https://github.com/danarrigo/grindset/blob/a8c3f87e9e310841f93f05a2a6678695b1523bbb/.proof/feat-block-warning-and-timer-end/after-settings-mobile.png?raw=true) |
| ![Settings, desktop](https://github.com/danarrigo/grindset/blob/a8c3f87e9e310841f93f05a2a6678695b1523bbb/.proof/feat-block-warning-and-timer-end/before-settings-desktop.png?raw=true) | ![Settings, desktop](https://github.com/danarrigo/grindset/blob/a8c3f87e9e310841f93f05a2a6678695b1523bbb/.proof/feat-block-warning-and-timer-end/after-settings-desktop.png?raw=true) |
| ![Focus done, mobile](https://github.com/danarrigo/grindset/blob/a8c3f87e9e310841f93f05a2a6678695b1523bbb/.proof/feat-block-warning-and-timer-end/before-focus-done-mobile.png?raw=true) | Breaks on (unchanged): ![Focus done, mobile](https://github.com/danarrigo/grindset/blob/a8c3f87e9e310841f93f05a2a6678695b1523bbb/.proof/feat-block-warning-and-timer-end/after-focus-done-mobile.png?raw=true) Breaks off: ![Focus done, breaks off](https://github.com/danarrigo/grindset/blob/a8c3f87e9e310841f93f05a2a6678695b1523bbb/.proof/feat-block-warning-and-timer-end/after-focus-done-mobile-no-breaks.png?raw=true) |
| ![Focus menu, mobile](https://github.com/danarrigo/grindset/blob/a8c3f87e9e310841f93f05a2a6678695b1523bbb/.proof/feat-block-warning-and-timer-end/before-focus-menu-mobile.png?raw=true) | Breaks on: ![Focus menu](https://github.com/danarrigo/grindset/blob/a8c3f87e9e310841f93f05a2a6678695b1523bbb/.proof/feat-block-warning-and-timer-end/after-focus-menu-mobile.png?raw=true) Breaks off: ![Focus menu, breaks off](https://github.com/danarrigo/grindset/blob/a8c3f87e9e310841f93f05a2a6678695b1523bbb/.proof/feat-block-warning-and-timer-end/after-focus-menu-mobile-no-breaks.png?raw=true) |
| ![Focus done, desktop](https://github.com/danarrigo/grindset/blob/a8c3f87e9e310841f93f05a2a6678695b1523bbb/.proof/feat-block-warning-and-timer-end/before-focus-done-desktop.png?raw=true) | Breaks on: ![Focus done, desktop](https://github.com/danarrigo/grindset/blob/a8c3f87e9e310841f93f05a2a6678695b1523bbb/.proof/feat-block-warning-and-timer-end/after-focus-done-desktop.png?raw=true) Breaks off: ![Focus done, desktop, breaks off](https://github.com/danarrigo/grindset/blob/a8c3f87e9e310841f93f05a2a6678695b1523bbb/.proof/feat-block-warning-and-timer-end/after-focus-done-desktop-no-breaks.png?raw=true) |
| No dialog: Lock in started the breathing minute right away | ![Android permission dialog](https://github.com/danarrigo/grindset/blob/a8c3f87e9e310841f93f05a2a6678695b1523bbb/.proof/feat-block-warning-and-timer-end/after-android-permission-dialog.png?raw=true) |
| ![Weekly insights, mobile](https://github.com/danarrigo/grindset/blob/a8c3f87e9e310841f93f05a2a6678695b1523bbb/.proof/feat-block-warning-and-timer-end/before-weekly-mobile.png?raw=true) | ![Weekly insights, mobile](https://github.com/danarrigo/grindset/blob/a8c3f87e9e310841f93f05a2a6678695b1523bbb/.proof/feat-block-warning-and-timer-end/after-weekly-mobile.png?raw=true) |
| ![Weekly insights, desktop](https://github.com/danarrigo/grindset/blob/a8c3f87e9e310841f93f05a2a6678695b1523bbb/.proof/feat-block-warning-and-timer-end/before-weekly-desktop.png?raw=true) | ![Weekly insights, desktop](https://github.com/danarrigo/grindset/blob/a8c3f87e9e310841f93f05a2a6678695b1523bbb/.proof/feat-block-warning-and-timer-end/after-weekly-desktop.png?raw=true) |

Screens were rendered by Flutter widget tests on Linux (the same way as the repo's goldens), at 2x. "Before" comes from the base branch. The Settings shots have no "Timer notifications" row because that row only shows where notifications exist (Windows or Android).

Goldens regenerated, because the Settings page grew: `test/goldens/settings-study-switch.png` and `test/goldens/mobile-appearance-dark.png`. Both checked by eye; only the new switches moved things down.

### Checks
| Check | Command | Result |
|---|---|---|
| Static analysis | `flutter analyze` | ✅ No issues |
| All tests | `flutter test` | ✅ 484 passed, 1 skipped |
| Formatting of touched files | `dart format` | ✅ Clean (files that were unformatted before were left as they were) |
| CI "Verify and build" | GitHub Actions | ✅ Passed on a8c3f87 (same code as f659589 plus screenshots): checks, Android, Windows, website, database. The run on f659589 itself was cancelled because the next push replaced it. |

### Files changed
- `lib/core/block_warning.dart` — new: works out when and why the app in front gets blocked within 2 minutes, and the notice text; no notifications in it, so it is tested directly.
- `lib/app_controller.dart` — runs the block warning each second for the app in front (reusing cached totals, nothing when no rule covers it), remembers approaches; timer notifications on by default; Focus done text; breaks switch; start from a notice; ask-once permission.
- `lib/platform/completion_alerts.dart` — block warning notice (ID 4309); timer notice titles, texts, buttons and payload; hears presses for the timer, including the press that started the app on Android.
- `lib/main.dart` — a timer button starts the timer; the notice, or a button during a session, opens the Windows window.
- `lib/app.dart` — Lock in asks once on Android; breaks off offers focus after a session and hides "Switch to break".
- `lib/ui/home/settings_page.dart` — the two new switches.
- `lib/data/local_store.dart` — both new settings are part of the export.
- `lib/core/focus_session.dart` — shared "time focused between two moments", used by today's figure and Weekly insights.
- `lib/core/weekly_insights.dart`, `lib/ui/weekly_insights_panel.dart` — focus per day and for the week.
- Tests: `test/block_warning_test.dart` (new), `test/completion_alerts_test.dart`, `test/weekly_insights_test.dart`, `test/widget_test.dart`, `test/insights_profiles_health_panel_test.dart`, `test/storage_test.dart`, `test/device_data_test.dart`, `test/budget_warning_test.dart`, two goldens.

### Check it yourself
1. Settings > Notifications: "Before an app is blocked" is on. Settings > General: "Breaks between sessions" is on.
2. Make a rule with a daily limit for an app, use it until about 2 minutes are left, keep it open: one notice "<App> closes in 2 min" / "Its daily limit is almost reached." Keep using it, switch away and back: no second notice.
3. Set Lock hours to start a minute or two from now and keep a Lock-hours app in front: "Lock hours start at <time>."
4. Start a 1-minute focus session and leave Grindset: "Focus done" with "1 min focused." and buttons Start break and Focus again. Press Start break: a break starts with your usual break length, without opening the window on Windows.
5. Turn "Breaks between sessions" off and finish a session: the Focus page says Focus done and offers Lock in; the menu has no Switch to break; the notice only has Focus again.
6. On a fresh Android install with notifications not allowed, tap Lock in: the "Get told when the timer ends?" question appears once; either answer starts the breathing minute.
7. Activity > Weekly insights: a "Focused" figure (or "Focused on all devices" with one device chosen) and "… focused" under days with focus.

### Not verified & risks
- Real notifications were not seen on Windows or Android: whether they pop up, whether Android shows the buttons, and whether Windows starts the timer from a button without showing the window. All tests mock the OS notification channel.
- On Windows a button uses the default (foreground) activation; Windows may still bring Grindset forward on some setups. If Grindset is not running when a Windows button is pressed, nothing starts (only Android handles a press that launches the app, as the task asked).
- Android buttons open the app (like the update notice), because a press handled without opening the app would need a background handler.
- The warning uses the in-memory usage that blocking itself uses, which reloads every 5 seconds, so the minutes shown can be a few seconds off. Earned minutes gained by focusing while the app stays open are not foreseen.
- The waiting "Focus done" text is refreshed when the session, rules, earned-time settings or the breaks switch change; a change synced from another device refreshes it on the next sync.
- Docs now out of date (not edited, as asked): `docs/completion-alerts.md` (says alerts are turned on in Settings, old "Focus complete" title, no buttons), `README.md` features table (no rows for the block warning or the breaks switch; Timer and Weekly insights rows don't mention the new parts), `docs/recorded-insights.md` (no focus figures).

### Decisions & assumptions
- "Focused on all devices" shows whenever the page shows one device, including on a device without an account, where "this device" is the only choice; "Focused" shows with All devices selected.
- Lock hours and set-time warnings are shared by start time: two apps under Lock hours starting at the same time get one notice; set times are per rule. Each AI pass's end is its own approach.
- With several visible apps (Android) or a browser and its site (Windows), the earliest block among them is the one announced.
- A device reset starts with timer notifications on again, like a new install (one existing test expected off after reset).
- The question "asked once" is remembered on the device (`timer_permission_asked`), not exported.
- The weekly figure "0 min" shows when there was no focus that week; days without focus get no line.
- The block warning, timer buttons and breaks switch share the controller and notification code, so they are one commit; Weekly insights is a separate commit.

### Links
- Branch: [feat/block-warning-and-timer-end](https://github.com/danarrigo/grindset/tree/feat/block-warning-and-timer-end)
- Last code commit: [f659589](https://github.com/danarrigo/grindset/commit/f659589fced0e586c99a68d2da9a8a40c85b347d); screenshots: [a8c3f87](https://github.com/danarrigo/grindset/commit/a8c3f87e9e310841f93f05a2a6678695b1523bbb)
- CI: [run 51038983415, success](https://github.com/danarrigo/grindset/actions/runs/51038983415) on a8c3f87; [run 51038925796](https://github.com/danarrigo/grindset/actions/runs/51038925796) on f659589 was cancelled by the newer push

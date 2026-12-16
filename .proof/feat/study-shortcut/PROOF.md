## ✅ Proof
**Verification level:** 2 Standard - a user-facing feature across Dart and the Windows native runner, with no data or schema change. I found nothing riskier than that: the hotkey only calls the existing `startStudy`/`endStudy`.

### Tasks
| Task | Status | Outcome |
|---|---|---|
| 1. Global hotkey | ✅ | The Windows runner registers Ctrl+Alt+Shift+S with `RegisterHotKey` on Grindset's own window, so it works while the window is hidden in the tray. A press sends `studyHotkey` over `app.grindset/windows`. Dart then ends the running study period, or starts one when the switch offers it, or leaves things alone. The hotkey is registered only while tracking is on, released when tracking is turned off, and released on exit. |
| 2. Registration fails | ✅ | If another app holds the combo, the runner reports false and nothing crashes. Dart keeps that as `studyHotkeyRegistered`. The tray then shows the plain label, no tip is shown, and Settings says the shortcut is taken. |
| 3. Toast on every press | ✅ | Each press shows one of these toasts: "Studying: <app>", "Done studying / <app> counts again.", "Study switch / Open an app or site from your blocking rules to study in it.", or "Study switch / <app> is blocked now. The study switch can't open it." They go through the existing Windows notification path and have no buttons. |
| 4. Tray label shows the shortcut | ✅ | When the hotkey is registered, the label reads e.g. "Studying: YouTube⇥Ctrl+Alt+Shift+S" with a real tab. I checked tray_manager 0.8.3 → nativeapi 0.5.10: the label goes straight to Win32 `AppendMenuW`/`SetMenuItemInfoW`, and the WinUI3 menu path is off by default. Windows should right-align the text after the tab. |
| 5. One-time tip | ✅ | The first time a blocking-rule app or site is in front and usable on Windows, one toast appears: "Studying in <app>? / Press Ctrl+Alt+Shift+S so it doesn't count." The `study_tip_shown` setting is stored on this device only, so the tip never comes back. It is skipped when the hotkey isn't registered or notifications aren't available, and it never shows on Android. |
| 6. Settings line | ✅ | A line under the Earned time row, in the page's grey 13px description style. The Windows and Android texts are as specified. When another app holds the shortcut, Windows says: "Study switch: Ctrl+Alt+Shift+S is in use by another app, so use the tray menu…". It shows only while tracking is on (see Decisions). |
| 7. Tests | ✅ | Dart tests cover every listed case (below). The native code isn't unit-tested. CI's Windows job compiles `windows/runner` and passed. |

### Tests
- **New tests (8):**
  - Study switch: the hotkey is held only while tracking is on.
  - A mocked `studyHotkey` press starts studying with the right toast, and a second press ends it with the right toast.
  - A press with no rule app in front changes nothing and shows the "Open an app or site…" toast.
  - A press in a blocked app says it's blocked.
  - The tip shows exactly once, is stored, and stays gone after a restart.
  - When the hotkey is held by another app: registered is false and no tip shows.
  - Tray: the label has the shortcut only when one is given, and a click still works.
  - Widget: the Settings line for Windows with the shortcut, Windows without it, Android, and nothing while tracking is off. It includes a new golden.
- **Changed test fakes:** three fake Windows trackers (in the widget, insights and update-notice tests) now answer the new `setStudyHotkey` call. Without that, an unanswered platform call in widget tests hangs. The existing study-switch mock also answers it.
- **Totals:** `flutter test` gives 343 passed, 1 skipped (the opt-in live-cloud test, skipped as before), 0 failed.

### UI changes
This is the new golden of the Earned time group in Settings on Windows, with the shortcut registered:

![Settings study switch line](https://github.com/danarrigo/grindset/blob/b2679e056d1d6b5c14b75007dc0ef83ad9717a39/.proof/feat/study-shortcut/settings-study-switch.png?raw=true)

The existing `desktop-settings.png` golden didn't change, because that test uses an unsupported tracker and the line only shows on Windows or Android.

### Checks
| Check | Command | Result |
|---|---|---|
| Static analysis | `flutter analyze` (Flutter 3.47.9) | No issues |
| Unit + widget tests | `flutter test` | 343 passed, 1 skipped, 0 failed |
| CI "Verify and build" | push of `1d6b631` | ✅ success. Every job passed: checks, android, windows (`flutter build windows`, native startup/close-to-tray test, installer verification), database, website. publish and Signed Android were skipped as usual for a non-main branch. |

### Files changed
- `windows/runner/activity_probe.cpp`, `.h`: `setStudyHotkey` method, `RegisterHotKey`/`UnregisterHotKey`, `WM_HOTKEY` → `studyHotkey`, unregister in the destructor.
- `lib/platform/native_tracker.dart`: `setWindowsStudyHotkey`, `onWindowsStudyHotkey`, and dispatch of `studyHotkey`.
- `lib/app_controller.dart`: `studyShortcut`, `studyHotkeyRegistered`, `studyHotkeyPressed` (toggle + toasts), the one-time tip, and registration on init and tracking on/off. The rule-app lookup is pulled out of `studySwitch`, with unchanged behaviour.
- `lib/platform/completion_alerts.dart`: `showStudy(title, body)` toast.
- `lib/platform/desktop_lifecycle.dart`, `lib/main.dart`: the tray label gets `\tCtrl+Alt+Shift+S` when registered.
- `lib/ui/home/settings_page.dart`: the study switch line under Earned time.
- Tests: `test/study_switch_test.dart`, `test/desktop_lifecycle_test.dart`, `test/widget_test.dart` (+ `test/goldens/settings-study-switch.png`), and small fake updates in `test/insights_profiles_health_panel_test.dart` and `test/update_notice_test.dart`.

### Check it yourself (on a Windows PC)
1. Install the build from this branch (CI's Windows job builds it, or run `flutter build windows`), and turn tracking on.
2. Make a blocking rule with a daily limit for YouTube (or any app). Turn earned time off, or make sure you have earned minutes left.
3. Open YouTube in the browser. You should see one toast: "Studying in YouTube? Press Ctrl+Alt+Shift+S so it doesn't count." Close and reopen Grindset and visit again: no second tip.
4. Hide Grindset to the tray. With YouTube in front, press Ctrl+Alt+Shift+S. You should see a toast "Studying: YouTube", and the tray right-click menu should show "Done studying" with "Ctrl+Alt+Shift+S" right-aligned.
5. Press it again. You should see "Done studying / YouTube counts again."
6. Switch to an app that isn't in a rule (e.g. Notepad) and press it. You should see "Open an app or site from your blocking rules to study in it." Then let a rule app's limit run out and press it there. You should see "<app> is blocked now…".
7. Settings → Blocking: the line under Earned time names the shortcut.
8. To test a taken shortcut: quit Grindset, have another tool (e.g. AutoHotkey `^!+s::return`) grab Ctrl+Alt+Shift+S, then start Grindset. The tray item should show no shortcut, no tip should appear, and Settings should say the shortcut is in use by another app.
9. Turn tracking off. Pressing the combo should do nothing.

### Not verified & risks
- ⚠️ **Not seen live:** I can't run Windows here, so the hotkey, toasts, tip and tray text haven't been seen on a real PC. CI proves the runner compiles and that the app starts and closes to the tray. It doesn't press the hotkey.
- Tray tab alignment: this is based on reading the nativeapi source (plain Win32 menus), not on seeing it.
- Registration is attempted at startup and when tracking turns on. If another app releases the combo later, Grindset won't pick it up until tracking is toggled or the app restarts.
- The tip and toasts use the app's display name. If Windows hasn't returned an app's details yet, the name can briefly be the exe name (e.g. "player"), the same as the tray label today.
- The press toasts show even when "Timer notifications" is off, like the existing site-closed and tracking-problem toasts do.

### Decisions & assumptions
- The Settings line shows only while tracking is on (Windows or Android). The switch does nothing with tracking off, and saying "in use by another app" then would be wrong, because Grindset releases the hotkey when tracking is off.
- Toast wording: the "nothing could start" cases use the title "Study switch". The start toast adds the body "This time doesn't count. Press Ctrl+Alt+Shift+S again when you're done." The tip is split into title "Studying in <app>?" and body "Press Ctrl+Alt+Shift+S so it doesn't count."
- The tip is stored as soon as it is requested, and only when a notification path exists. With `--no-alerts` it is never marked as shown.
- Presses are ignored while tracking is off, as a second guard behind unregistering.
- The registration call has a 5 s timeout, so a missing native answer can't stall startup.

### Links
- Branch: https://github.com/danarrigo/grindset/tree/feat/study-shortcut
- Code commit: https://github.com/danarrigo/grindset/commit/1d6b6317023558428ab6648680438e60d2fcab14
- CI "Verify and build" on `1d6b631`: ✅ success. https://github.com/danarrigo/grindset/actions/runs/49756322467

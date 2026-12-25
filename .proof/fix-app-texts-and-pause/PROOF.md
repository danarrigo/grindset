## Proof

**Verification level:** 3 High risk - sign-in messages and the locking logic.

### Tasks

| Task | Result | What changed |
|---|---|---|
| 1. Plain errors in Account & cloud | Done | Every error there, including "Sync problem", is now a plain sentence, such as "Wrong email or password." Unknown errors get a general sentence with the short code if there is one. The app's own sentences appear as written. |
| 2. Address that already has an account | Done | It says "This address already has an account, so sign in or reset the password." An unconfirmed address still gets "Check your email". |
| 3. "Shut" only when true | Done | The green line, "apps stay shut" and "rules are locked now" appear only for what this device blocks now. The list of apps stays. |
| 4. Typed app names | Done | A name ending in .exe becomes a Windows app, in any letter case, with spaces, a folder or quotes. Web addresses ending in .exe stay websites. |
| 5. Activity on phones | Done | Under 600 px the buttons sit below the name and bar. Wide windows are identical to before. |
| 6. The pause before unlocking | Done | With no earned minutes left, the changes strict mode refuses then ask first, also during a break. So does shortening or turning off the pause. |
| 7. Tests that fail on the old code | Done | Every changed behaviour has a test that failed on the old code. |
| 8. Docs | Done | I searched docs/ and found no sentence that became wrong, so nothing changed there. |

### Tests

- **Sign-in and sync:** wrong password, unconfirmed email, too many tries, no connection, timeout, refused password, unknown errors, existing address, and seven kinds of sync problem.
- **Focus page:** a break, a break with no earned minutes, tracking off, a paused session, one site opened by the AI, and Android.
- **Typed names:** eleven ways to type a Windows app and five web addresses.
- **Activity:** 320, 360, 390 and 599 px, each with 100% and 200% text, plus a wide window.
- **The pause:** each guarded change, a break, the two minutes after a passed pause, strict mode unchanged, and the Settings and offline edit screens.
- **Totals:** 36 new tests; 688 passed and 1 skipped (before: 652 passed, 1 skipped). I ran the new tests on the old code: 33 failed as intended. The other 3 guard behaviour that must stay the same: wide windows, strict mode's refusals, and no question while the pause is off.
- **Existing tests changed:** the offline edit test now also covers the pause and fails on the old code. The sign-up test now uses a realistic answer for an unconfirmed address, because its old one was the answer for an existing address.
- **Reference images:** four changed on purpose, not one. Two show the new phone rows (`activity-sessions-button`, `activity-study-sessions`) and two show the new pause description (`desktop-settings`, `settings-study-switch`).

### UI changes

**Activity at 360 px**

| Before | After |
|---|---|
| ![before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/activity-360x800-light-before.png?raw=true) | ![after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/activity-360x800-light-after.png?raw=true) |

**Focus page with tracking off**

| Before | After |
|---|---|
| ![before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/focus-tracking-off-390x844-light-before.png?raw=true) | ![after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/focus-tracking-off-390x844-light-after.png?raw=true) |

**Focus page during a break**

| Before | After |
|---|---|
| ![before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/focus-break-390x844-light-before.png?raw=true) | ![after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/focus-break-390x844-light-after.png?raw=true) |

**Wrong password**

| Before | After |
|---|---|
| ![before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/account-wrong-password-390x844-light-before.png?raw=true) | ![after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/account-wrong-password-390x844-light-after.png?raw=true) |

**Address that already has an account**

| Before | After |
|---|---|
| ![before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/account-existing-address-390x844-light-before.png?raw=true) | ![after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/account-existing-address-390x844-light-after.png?raw=true) |

All screenshots:

| Screen | Light | Dark |
|---|---|---|
| Activity, 360x800 | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/activity-360x800-light-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/activity-360x800-light-after.png?raw=true) | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/activity-360x800-dark-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/activity-360x800-dark-after.png?raw=true) |
| Activity, 320x700 | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/activity-320x700-light-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/activity-320x700-light-after.png?raw=true) | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/activity-320x700-dark-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/activity-320x700-dark-after.png?raw=true) |
| Activity, 1280x900 (identical) | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/activity-1280x900-light-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/activity-1280x900-light-after.png?raw=true) | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/activity-1280x900-dark-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/activity-1280x900-dark-after.png?raw=true) |
| Activity, 360x800, 200% text | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/activity-360x800-text200-light-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/activity-360x800-text200-light-after.png?raw=true) | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/activity-360x800-text200-dark-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/activity-360x800-text200-dark-after.png?raw=true) |
| Focus in Lock hours, during a break, 390x844 | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/focus-break-390x844-light-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/focus-break-390x844-light-after.png?raw=true) | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/focus-break-390x844-dark-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/focus-break-390x844-dark-after.png?raw=true) |
| Focus in Lock hours, during a break, 1280x900 | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/focus-break-1280x900-light-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/focus-break-1280x900-light-after.png?raw=true) | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/focus-break-1280x900-dark-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/focus-break-1280x900-dark-after.png?raw=true) |
| Focus in Lock hours, tracking off, 390x844 | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/focus-tracking-off-390x844-light-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/focus-tracking-off-390x844-light-after.png?raw=true) | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/focus-tracking-off-390x844-dark-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/focus-tracking-off-390x844-dark-after.png?raw=true) |
| Focus in Lock hours, tracking off, 1280x900 | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/focus-tracking-off-1280x900-light-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/focus-tracking-off-1280x900-light-after.png?raw=true) | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/focus-tracking-off-1280x900-dark-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/focus-tracking-off-1280x900-dark-after.png?raw=true) |
| Account & cloud, wrong password, 390x844 | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/account-wrong-password-390x844-light-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/account-wrong-password-390x844-light-after.png?raw=true) | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/account-wrong-password-390x844-dark-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/account-wrong-password-390x844-dark-after.png?raw=true) |
| Account & cloud, wrong password, 1280x900 | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/account-wrong-password-1280x900-light-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/account-wrong-password-1280x900-light-after.png?raw=true) | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/account-wrong-password-1280x900-dark-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/account-wrong-password-1280x900-dark-after.png?raw=true) |
| Account & cloud, existing address, 390x844 | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/account-existing-address-390x844-light-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/account-existing-address-390x844-light-after.png?raw=true) | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/account-existing-address-390x844-dark-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/account-existing-address-390x844-dark-after.png?raw=true) |
| Account & cloud, existing address, 1280x900 | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/account-existing-address-1280x900-light-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/account-existing-address-1280x900-light-after.png?raw=true) | [before](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/account-existing-address-1280x900-dark-before.png?raw=true) · [after](https://github.com/danarrigo/grindset/blob/c07ed68bb930b2c07c8effce187029c11bee8743/.proof/fix-app-texts-and-pause/account-existing-address-1280x900-dark-after.png?raw=true) |

### Checks

| Check | Command | Result |
|---|---|---|
| Code analysis | `flutter analyze` | No issues |
| All app tests | `flutter test` | 688 passed, 1 skipped |
| Extension, site and tool tests | `node --test` | 68 passed |
| Workflow on the last code commit | `Verify and build` | [Passed](https://github.com/danarrigo/grindset/actions/runs/51791873423), including the Windows and Android builds. Release jobs and the live cloud test were skipped, as they don't run for a branch. |

### Files changed

- [lib/ui/cloud_panel.dart](https://github.com/danarrigo/grindset/blob/024f8bfeac9fc187c95ccf3572adcf625a012bf0/lib/ui/cloud_panel.dart?raw=true): plain error sentences, existing address, pause before an offline edit
- [lib/ui/source_label.dart](https://github.com/danarrigo/grindset/blob/024f8bfeac9fc187c95ccf3572adcf625a012bf0/lib/ui/source_label.dart?raw=true): works out what this device blocks now; the app list uses it
- [lib/app.dart](https://github.com/danarrigo/grindset/blob/024f8bfeac9fc187c95ccf3572adcf625a012bf0/lib/app.dart?raw=true): Focus page texts, reason shown in the pause
- [lib/ui/rule_editor.dart](https://github.com/danarrigo/grindset/blob/024f8bfeac9fc187c95ccf3572adcf625a012bf0/lib/ui/rule_editor.dart?raw=true): typed .exe names
- [lib/ui/home/activity_page.dart](https://github.com/danarrigo/grindset/blob/024f8bfeac9fc187c95ccf3572adcf625a012bf0/lib/ui/home/activity_page.dart?raw=true): buttons below the name in narrow windows
- [lib/app_controller.dart](https://github.com/danarrigo/grindset/blob/024f8bfeac9fc187c95ccf3572adcf625a012bf0/lib/app_controller.dart?raw=true): the pause with no earned minutes left
- [lib/ui/home/settings_page.dart](https://github.com/danarrigo/grindset/blob/024f8bfeac9fc187c95ccf3572adcf625a012bf0/lib/ui/home/settings_page.dart?raw=true): description of the pause
- [lib/ui/focus_profiles_panel.dart](https://github.com/danarrigo/grindset/blob/024f8bfeac9fc187c95ccf3572adcf625a012bf0/lib/ui/focus_profiles_panel.dart?raw=true): reason shown in the pause
- [test/cloud_panel_test.dart](https://github.com/danarrigo/grindset/blob/024f8bfeac9fc187c95ccf3572adcf625a012bf0/test/cloud_panel_test.dart?raw=true): tests
- [test/rule_editor_test.dart](https://github.com/danarrigo/grindset/blob/024f8bfeac9fc187c95ccf3572adcf625a012bf0/test/rule_editor_test.dart?raw=true): tests
- [test/unlock_pause_test.dart](https://github.com/danarrigo/grindset/blob/024f8bfeac9fc187c95ccf3572adcf625a012bf0/test/unlock_pause_test.dart?raw=true): tests
- [test/widget_test.dart](https://github.com/danarrigo/grindset/blob/024f8bfeac9fc187c95ccf3572adcf625a012bf0/test/widget_test.dart?raw=true): tests
- Four reference images in test/goldens, named above.

### Check it yourself

1. In Settings, sign in with a wrong password. You see "Wrong email or password."
2. Create an account with an address that already has one. You are told to sign in or reset the password.
3. During Lock hours, turn tracking off and open Focus. The banner says "Tracking is off, so nothing is locked" and the green line is gone.
4. Add a rule and type `"C:\Games\My Game.exe"`. The result reads "Add my game.exe", with "Windows app" below it.
5. Open Activity on a phone. Names are readable and the buttons sit below the bar.
6. With strict mode off, the pause on, a blocking rule and no earned minutes, turn earned time off, then set the pause to Off. Both ask for a reason and a wait.

### Not verified & risks

- Not tried on a real Windows PC or Android phone. Screens were rendered in tests, and CI only built the apps.
- Not tried against the real sign-in server. The tests use made-up answers in the format its library expects.
- With 200% text at 360 px, nothing overflows, but long names are still shortened ("Instag...") next to a long time.
- On Android, websites no longer count as shut, because the app does not block websites there. Phones with only website rules now read "Nothing is locked on this device now".

### Decisions & assumptions

- With tracking off, the banner gives the reason instead of a rule count. If nothing is blocked for another reason, it says "Nothing is locked on this device now".
- During a break with no earned minutes, apps still count as shut, because they are.
- If the AI opened one site, only the others count as shut.
- Screen readers now hear "to keep shut while you focus" when nothing is shut, instead of "stay shut".
- The pause gives "while no earned time is left" as its reason in the new case. The setting's description now mentions this too.
- Applying a saved offline edit also asks first, because strict mode refuses it then.
- If strict mode is on, shortening the pause with no earned minutes still works, as before.
- A sign-in page from a public network counts as no connection.
- Sync errors are stored as text by the sync code, which was out of scope, so the panel recognises them from that text.
- Suggestion for later: the totals at the top of Activity are cut off at 320 px ("1 hr 35 ...").

### Links

- Branch: [fix/app-texts-and-pause](https://github.com/danarrigo/grindset/tree/fix/app-texts-and-pause)
- Code commit: [024f8bf](https://github.com/danarrigo/grindset/commit/024f8bfeac9fc187c95ccf3572adcf625a012bf0)
- CI: [Verify and build, passed](https://github.com/danarrigo/grindset/actions/runs/51791873423)

# Proof: "Breaks between sessions" is off by default

Commit: 7bcb31c

## Change
`AppController.breaksBetweenSessions` starts as `false`, and `session_breaks_enabled` loads as `== 'true'`.
Fresh installs, and anyone who never touched the switch, have it off. A saved `'true'` stays on.

## Screenshots
| | Before | After |
|---|---|---|
| Settings | ![](before-settings.png) | ![](after-settings.png) |
| Focus menu | ![](before-menu.png) | ![](after-menu.png) |

## Checks (Flutter 3.47.9, Linux)
- `flutter analyze`: no issues
- `flutter test`: 882 passed, 1 skipped
- `node --test extension/*.test.js test/site/*.test.mjs test/tool/*.test.mjs`: 91 passed

## Tests
- Default: a finished focus stays on focus, the menu has no `Switch to break`, and the alert has no break button.
- Turned on in Settings: menu and `Start break` appear, and it stays on after a restart (a second controller on the same store).
- Turned on: the completion alert offers `Start break`.
- Existing break-timer tests opt in.
- Goldens updated: `mobile-menu`, `mobile-appearance-dark`, `settings-study-switch`.

## Not done
- The Settings description still ends "Turn it off to only focus.", which reads oddly now that the switch starts off.
- Not tried on a real Windows or Android device.

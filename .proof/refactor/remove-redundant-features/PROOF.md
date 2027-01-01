# Proof: remove redundant features, make breathing opt-in

**Verification level:** 2 (Standard)

## Tasks

| Task | Result |
| --- | --- |
| Remove Focus profiles (Rules button, Focus menu item, code and tests) | ✅ |
| Keep earned-time rule data sync-compatible | ✅ No sync or database change |
| Remove Pause before unlocking, its countdown, the reason log and the 15-minute break | ✅ |
| Keep Pomodoro breaks and the AI unlock check | ✅ |
| Remove the dead unlock-pause handling in the app-to-browser link and the extension | ✅ |
| Remove 80% Budget warnings (switch, notification, banners) | ✅ |
| Keep the 2-minute "Before an app is blocked" notice | ✅ |
| Breathing screen is opt-in under Settings > General, off by default | ✅ |
| Tests for both breathing off and on | ✅ |

## Tests

- Off by default: Lock in starts the session at once, with no breathing screen.
- On: the switch in Settings is remembered after reopening, and Lock in shows the breathing screen.
- A pause or break saved by the old version is ignored after upgrading.
- Old unlock reasons are still trimmed to 8 days in a data export.
- AI unlock tests were kept and pass.
- Tests that only covered removed features were deleted. Tests that mixed in a removed feature were rewritten to keep the rest.

## UI changes

Desktop and mobile screenshots are in this folder, named `<screen>-<before|after>-<desktop|mobile>.png` for: focus, menu, rules, settings, lock-in. Nine golden screenshots in `test/goldens/` were updated.

## Checks

| Check | Result |
| --- | --- |
| Analyze | ✅ No issues |
| Flutter tests | ✅ 882 passed, 1 skipped (before the change: 934 passed, 1 skipped) |
| JS tests | ✅ 91 passed |

## Files changed

- App: the Focus, Rules, Settings and Activity pages, the controller, block warnings, notifications, the account panel and the AI unlock dialog.
- Extension: popup message handling and its test.
- Deleted: the Focus profiles model and panel, the budget warning model, and their two test files.

## Check it yourself

1. Open Rules: there is only **Lock hours**, and no near-limit banner.
2. Open Settings: no Pause before unlocking or Budget warnings; **Breathing before focus** is off under General.
3. Tap **Lock in**: the session starts at once.
4. Turn breathing on, end the session, tap **Lock in**: the breathing screen shows.

## Not verified & risks

- Not run on a real Windows PC, Android phone or browser; screenshots come from test rendering.
- The Windows C++ tests were not run here (no native code changed).
- The AI check's server was not called; the app no longer sends it an unlock count, which the server code in this repo never read.
- `README.md` and `docs/` still describe the removed features (out of scope). They should be updated before a release.
- Without strict mode, nothing now slows down ending a session early or loosening a rule, beyond the usual confirmations. This includes anyone who had the pause turned on.
- Anyone who applied a Focus profile keeps its choice of rules. Each rule can be changed with **While I'm focusing** in the rule editor.
- The old notification channel "Budget warnings" may stay listed in Android's settings on existing installs.

## Decisions & assumptions

- On a phone, the **...** button is disabled while a session runs or is paused, because its menu would only hold Cancel. It looks only slightly dimmed.
- The unlock dialog keeps its old name and now handles only the AI check.
- The app no longer counts its own unlocks; the server still counts AI checks.
- Old saved settings and tables are left untouched and still appear in a data export. The new breathing setting is exported too.
- This removes user-facing features, so a release should be a minor version, not a patch.

## Links

- Branch: `refactor/remove-redundant-features`
- PR: Not opened (personal mode)

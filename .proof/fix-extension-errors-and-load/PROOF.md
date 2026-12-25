## Proof

**Verification level:** 2 Standard - user-facing behaviour across several files.

### Tasks

| Task | Result |
|---|---|
| 1. Plain errors on the pairing page, popup and blocked page | Done |
| 2. "Open the site" only when the site really opens | Done |
| 3. Block rules are written only when they differ from what the browser has | Done |
| 4. Faster answers from the app, with the same content | Done - about 12 ms for nine groups, slightly above the "around 10 ms" goal |
| 5. Tests for 1 to 4 that fail on the old code | Done |
| 6. Check of 2 and 3 with the real extension in Chromium | Done |
| 7. Docs sentences that became wrong | Done |

### Tests

What is tested:
- A refused connection or a timeout shows the plain "isn't running" message, with both the Chrome and the Firefox wording of the browser's own error.
- Other internal errors are replaced by a plain message. The wrong-code and unpaired messages stay.
- The blocked page offers the site only after the block rules are lifted, even if the block's end time has already passed. A lost pairing lifts them at once.
- Unchanged rules are not written again, also when the browser returns them in another shape. Lost rules are restored, real changes apply, and open tabs are still redirected.
- The app reads the day's usage once per limit, not once per site, and each blocked site keeps the same times as before.

New tests: 8 for the extension and 1 for the app. Three older tests were updated for the new wording and behaviour. All new and updated extension tests fail against the old extension. The new app test fails on the old code (22 reads of the usage list instead of at most 2).

Totals: app 653 passed, 1 skipped. Extension, site and tool tests 76 passed.

**Same answer as before:** the old and new app code were run on 6,000 random setups and gave identical output. The setups mixed daily and weekend limits, reached or not, schedules, Lock hours, running and paused focus sessions, breaks, strict mode, earned time with and without minutes, AI time on sites, study time, overlapping rules and subdomains.

**Time per answer** (all nine setup groups, about 8,000 usage rows, middle value of 15 runs, measured in the test build on a Linux sandbox):

| Setup | Before | After |
|---|---|---|
| Nine groups with daily limits | 99 to 160 ms | about 12 ms |
| Four groups with daily limits | about 56 ms | 6 to 7 ms |
| Nine groups, all inside a schedule | 9 to 11 ms | 8 to 11 ms |

**Real extension in Chromium, with a small stand-in for the app:**

| What happened | Before | After |
|---|---|---|
| Rule writes in 12 seconds with no change | 6 | 0 |
| Rules removed behind the extension's back | restored | restored |
| 5 seconds after the app closed | "Open the site", which led back to the blocked page | "Back to work" and "opens again shortly" |
| "Open the site" after the grace period | - | shown after 34 seconds, and the site opened |

### UI changes

Blocked page, just after Grindset closes:

| Before | After |
|---|---|
| ![before](before-blocked-just-closed.png) | ![after](after-blocked-just-closed.png) |

Blocked page, once the rules are lifted (after only):

![after](after-blocked-lifted.png)

Toolbar popup:

| Before | After |
|---|---|
| ![before](before-popup-closed.png) | ![after](after-popup-closed.png) |

Pairing page:

| Before | After |
|---|---|
| ![before](before-pair-closed.png) | ![after](after-pair-closed.png) |

### Checks

| Check | Command | Result |
|---|---|---|
| Code analysis | `flutter analyze` | No issues |
| App tests | `flutter test` | 653 passed, 1 skipped |
| Extension, site and tool tests | `node --test extension/*.test.js test/site/*.test.mjs test/tool/*.test.mjs` | 76 passed |
| Online checks | `Verify and build` workflow | Passed (release steps skipped, as expected for a branch) |

### Files changed

- `extension/background.js`, `blocked.js`, `policy.js`, `popup-view.js`
- `extension/background.test.js`, `blocked.test.js`, `policy.test.js`, `popup.test.js`
- `lib/app_controller.dart`
- `test/browser_bridge_test.dart`
- `docs/browser-extension.md`

### Check it yourself

1. Load the `extension/` folder from this branch, pair it, and add a rule that blocks a site now.
2. Open the site. You see the blocked page.
3. Quit Grindset from the tray. Within a few seconds the page says Grindset isn't running and the site opens again shortly. The button still says "Back to work".
4. Wait about 35 seconds. The button changes to "Open the site". Click it and the site loads.
5. With Grindset still closed, open the toolbar popup and try pairing from the settings page. Both say Grindset isn't running.
6. Start Grindset again. The site is blocked again.

### Not verified & risks

- Firefox and Zen were not run in a real browser; their error wording and rule shape are covered only by tests with stand-ins.
- The Windows app was not run with the extension; a stand-in answered in its place.
- Speed was not measured on Windows. The first answer after start can be slower (about 65 ms in the test runs).
- The 6,000-setup comparison was a temporary script and is not kept in the repository.
- While Grindset is closed, the blocked page still shows the last progress bar and time left.
- Users get the extension changes only with a release; no version was bumped.

### Decisions & assumptions

- Popup and pairing page text: "Grindset isn't running on this PC. Open it and try again."
- "Opens" is decided from the rules the browser actually holds for that address, not from the block's end time.
- Internal errors that are not a connection problem say "Something went wrong. Open Grindset and try again."
- A connection that drops or times out halfway through an answer also counts as "isn't running".
- The unpaired popup and the badge are unchanged.
- The docs sentence about disconnecting was already inaccurate about the grace period; it now describes it.
- Suggestions for later: the badge and hover text are still rewritten on every request, and the hover text "native app disconnected" could use plainer words.

### Links

- Branch: https://github.com/danarrigo/grindset/tree/fix/extension-errors-and-load
- Last code commit: https://github.com/danarrigo/grindset/commit/9393abc8021e87d67fbadb052fcb7c250a3db1ab
- CI (passed): https://github.com/danarrigo/grindset/actions/runs/51790262730

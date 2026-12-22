## ✅ Proof

**Verification level:** 2 Standard - a new popup and two new requests on the local, token-protected bridge. Saving a rule goes through the app's existing `saveRule` checks, so nothing new about strict mode or auth.

### Tasks
| Task | Result |
|---|---|
| Clicking the toolbar icon opens a small popup instead of the pairing page; the badge is unchanged | ✅ Done |
| `Connection settings` and `Pair this browser` open the existing pairing page | ✅ Done |
| Earned time row: minutes left, and at zero `Focus N more min to earn 1.` with the app's real number; hidden when the app sends no balance | ✅ Done |
| Current site: the app's name for it (or the host), and `No limit` / `N min left today` / `Daily limit reached`, using the limit with the least time left | ✅ Done |
| `Limit this site` with `How long a day?`, 15 min / 30 min / 1 hr and the honest one-line note; saves at once | ✅ Done |
| The saved rule matches the Activity page's `Limit` button: the whole service when known, otherwise the host; blocks while focusing | ✅ Done |
| `Change` for the site's own rule edits only its daily limit, keeping everything else | ✅ Done |
| A shared limit (like Social media) is named, shows the time left and says `Change it in Grindset.` with no button | ✅ Done |
| Longer limits go through strict mode; its refusal shows the app's words; the unlock pause says `Change this in Grindset. It asks for a reason first.` | ✅ Done |
| After saving, the popup shows the new state and the browser applies the rules at once | ✅ Done |
| Not paired, app not running, tracking off, an older app, non-website pages and Grindset's blocked page each show the right thing | ✅ Done |
| Keyboard only, visible focus, changes read out to screen readers | ✅ Done |
| Bridge: bearer token, extension origin via POST, 4 KB limit, only known keys, hosts only, minutes 1–1440, same error style | ✅ Done |
| Only the host crosses the bridge; nothing is logged or stored; asking does not count as use | ✅ Done |
| Tests for a web page calling the new requests | ✅ Done |

### Tests
- Extension: what the popup shows in each state (no limit, own limit, limit reached, shared, earned at zero, not paired, app closed, tracking off, older app, new tab, blocked page) — ✅ passing
- Extension: the background sends only the host, refuses requests from any page but the popup, falls back to the old app's balance, applies rules right after saving and passes on the app's refusal text — ✅ passing
- App bridge: signed out, wrong origin (web page, `null`, none), GET refused, bad host, full URL, bad minutes (0, 1441, decimals, text), extra keys, oversized body, a known service, an unknown host, a rule for only this service, a shared rule with the least-time-left choice, strict mode refusing a longer limit, the unlock pause, tracking off, earned minutes, asking leaves no usage, an app without these requests — ✅ passing
- New tests added: 10 extension tests in `extension/popup.test.js`, 13 bridge tests in `test/browser_bridge_test.dart`
- Totals: Flutter 461 passed, 0 failed, 1 skipped (already skipped before); Node 65 passed, 0 failed

### UI changes
Before: the icon opened the pairing page in a tab. After: the popup (300 px wide, so desktop and phone width do not apply to it).

| Before | After |
|---|---|
| ![before](before-icon-opens-pairing-desktop.png) | ![no limit](no-limit.png) |

After, every state: `picker.png`, `saved.png`, `own-limit.png`, `change-picker.png`, `limit-reached.png`, `earned-zero-new-tab.png`, `shared.png`, `unknown-host.png`, `strict-refused.png`, `unlock-pause.png`, `blocked-page.png`, `unpaired.png`, `offline.png`, `tracking-off.png`, `older-app.png`, `keyboard-focus.png`, `real-chromium-unpaired.png`.

### Checks
| Check | Command | Result |
|---|---|---|
| Analyzer | `flutter analyze` | ✅ No issues |
| Flutter tests | `flutter test` | ✅ 461 passed, 1 skipped |
| Node tests | `node --test extension/*.test.js test/site/*.test.mjs test/tool/*.test.mjs` | ✅ 65 passed |
| CI | Verify and build | ✅ success on 18cb5ba |
| Real Chromium | load the unpacked extension | ✅ loads; manifest has the popup; popup and real background worker show "Pair with Grindset" |

### Files changed
- `extension/manifest.json` — the icon opens `popup.html`; hover text is now just "Grindset"
- `extension/popup.html`, `extension/popup.js` — the popup page and its behaviour
- `extension/popup-view.js` — what the popup shows in each state, runnable without a browser
- `extension/popup.test.js` — tests for the popup's states and the background's new handlers
- `extension/background.js` — answers the popup (status and limit), refreshes rules after saving, passes on the app's refusal text; the old click-to-open-pairing handler is gone
- `extension/styles.css` — popup styles in the blocked page's look
- `lib/platform/browser_bridge.dart` — new `POST /v1/site` and `POST /v1/limit` requests
- `lib/core/site_limit.dart` — the rule the Limit button makes, and which limits cover a site
- `lib/app_controller.dart` — `siteStatus` and `limitSite`, together in one place after `websiteRestrictions`
- `lib/main.dart` — passes the two new callbacks to the bridge
- `test/browser_bridge_test.dart` — the new bridge tests

### Check it yourself
1. Build the Windows app from this branch, open it, and load `extension/` unpacked in Chrome or Edge; pair it.
2. Open youtube.com and click the Grindset icon: you should see `Earned time` (if a blocking rule exists), `YouTube  No limit` and `Limit this site`.
3. Click `Limit this site`, then `30 min`: it should say `30 min left today` with `Change`, and a new YouTube rule should appear in Rules.
4. Turn on strict mode, start a focus session, click `Change` then `1 hr`: the strict mode message should appear and the limit stays 30.
5. Open a new tab and click the icon: only earned time and `Connection settings`.

### Not verified & risks
- Not run against the real Windows app or a real browser talking to it; the bridge is covered by Dart tests on the real loopback server and controller.
- Not run in Firefox, Zen, Edge, Brave or Opera. Firefox shows `default_popup` from the same manifest, but nobody has seen it there.
- In real Chromium the popup was opened as a tab, not from the toolbar (headless Chromium has no toolbar), and only in the not-paired state.
- No real screen reader was used; announcements rely on a `role="status"` region.
- Docs now out of date (not edited, out of scope): `docs/browser-extension.md` (popup, new requests and which routes need an origin) and the extension line in `README.md`.

### Decisions & assumptions
- `Change` shows only when exactly one daily limit covers the site and it covers nothing but this service; with several limits, or any shared one, the popup names the one with the least time left and says `Change it in Grindset.`
- The app decides the rule to create or edit; the popup sends the rule id it saw, and if things changed in between, the app refuses with `This changed in Grindset. Try again.`
- Minutes left are rounded up, so `Daily limit reached` shows only once the limit really is reached.
- With tracking off, the earned row still shows if the app sends a balance, next to the tracking-off line.
- An older app is recognised by its 404 for `/v1/site`; the popup then reads earned time from the rules it already sends.
- This file uses relative image links because it can't contain its own commit's SHA; the final hand-back message uses absolute links pinned to that commit.

### Links
- Branch: `feat/extension-popup` (based on `fix/offer-ai-and-breaks-when-usable`)
- Code commit: 18cb5ba — CI: https://github.com/danarrigo/grindset/actions/runs/51036397977 (success)

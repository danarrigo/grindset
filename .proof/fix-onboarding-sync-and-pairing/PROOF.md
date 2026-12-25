## ✅ Proof

**Verification level:** 3 High risk - synced focus and rule state, and the tokens that let a browser talk to the app.

### Tasks
| Task | Result |
|---|---|
| 1. Onboarding tells the truth about earned time | ✅ Done |
| 2. "Never mind" cancels an AI check | ✅ Done |
| 3. Pairing a second browser keeps the first one paired | ✅ Done |
| 4. A new focus session after a pause survives the next sync | ✅ Done |
| 5. A second quick edit of a rule is not a conflict | ✅ Done |
| 6. The open timezone list keeps its place | ✅ Done |
| 7. Weekly insights keeps its place while it reloads | ✅ Done |
| 8. Lock in starts the focus that was on screen | ✅ Done |
| 9. Strict mode locks the timezone when no earned time is left | ✅ Done |

### Tests
- The full app test suite, the extension, site and tool tests, and the SQL checks — ✅ passing
- New tests added:
  - Onboarding: the new wording for 5 minutes and for 1 minute, the old wording with earned time off, and that the step fits at 360x640, 390x844, 840x640 and 1280x800, at normal and 1.3 text size.
  - AI check: a late yes after Never mind, after Android's back button, and after the block ended. Nothing is granted, logged, synced or announced.
  - Pairing: two browsers with the same origin, before and after a restart, for reads with and without an origin and for writes. Also the 10-token limit, tokens saved by 1.14.0, unreadable saved tokens, and disconnect.
  - Pause: ended by hand, ended by itself, resumed then ended, several pauses offline, a lost answer, a change from another device, and a pause this device never settled.
  - Rules: a second edit during a held sync, three quick edits, a first save still waiting, a change from another device, and two quick limits from the browser.
  - Timezone list: scroll position, arrow keys, typed filter, a change here, a change from another device, and choosing the same timezone.
  - Weekly insights on a real file: the report and scroll position during a reload, a failed reload, and a failed first load.
  - Lock in: after the full minute, with Start now, with Cancel, and with a session running elsewhere.
  - Strict mode: a refused timezone change, the same timezone, a timezone from another device, and unlocking by earning a minute.
  - SQL: the server accepts the end of a pause and then the competing session.
- Failed on the old code: 24 tests failed on a36cc99.
  - 1: two tests; the new wording was not there.
  - 2: three tests; the site or app was opened, or the block screen closed.
  - 3: four tests; an earlier browser got 401.
  - 4: five tests; the old session or its pause came back.
  - 5: two tests; the second edit became a conflict.
  - 6: two tests; the list jumped from 1200 to 20352 pixels, and arrow keys restarted from the top of the full list.
  - 7: two tests; only a spinner was left, or the report disappeared after a failed reload.
  - 8: two tests; a break started instead of focus.
  - 9: two tests; the timezone change was allowed, and choosing the same timezone was refused.
- The other new tests also pass on the old code. They guard behaviour that had to stay, such as real conflicts and a pause this device never settled. The added SQL check passes on the old code too, because the server did not change.
- Totals: 595 passed, 0 failed, 1 skipped in the app suite (562 passed before). 68 passed in the extension, site and tool tests. All 10 SQL files passed.

### UI changes
| Before | After |
|---|---|
| 390 px, None<br>![before-mobile-none](https://github.com/danarrigo/grindset/blob/b19b8bf60af53b7e7d704b66bc441b48377e5ac3/.proof/fix-onboarding-sync-and-pairing/before-mobile-none.png?raw=true) | 390 px, None<br>![after-mobile-none](https://github.com/danarrigo/grindset/blob/b19b8bf60af53b7e7d704b66bc441b48377e5ac3/.proof/fix-onboarding-sync-and-pairing/after-mobile-none.png?raw=true) |
| 390 px, 30 min<br>![before-mobile-30min](https://github.com/danarrigo/grindset/blob/b19b8bf60af53b7e7d704b66bc441b48377e5ac3/.proof/fix-onboarding-sync-and-pairing/before-mobile-30min.png?raw=true) | 390 px, 30 min<br>![after-mobile-30min](https://github.com/danarrigo/grindset/blob/b19b8bf60af53b7e7d704b66bc441b48377e5ac3/.proof/fix-onboarding-sync-and-pairing/after-mobile-30min.png?raw=true) |
| 1280 px, None<br>![before-desktop-none](https://github.com/danarrigo/grindset/blob/b19b8bf60af53b7e7d704b66bc441b48377e5ac3/.proof/fix-onboarding-sync-and-pairing/before-desktop-none.png?raw=true) | 1280 px, None<br>![after-desktop-none](https://github.com/danarrigo/grindset/blob/b19b8bf60af53b7e7d704b66bc441b48377e5ac3/.proof/fix-onboarding-sync-and-pairing/after-desktop-none.png?raw=true) |
| 1280 px, 30 min<br>![before-desktop-30min](https://github.com/danarrigo/grindset/blob/b19b8bf60af53b7e7d704b66bc441b48377e5ac3/.proof/fix-onboarding-sync-and-pairing/before-desktop-30min.png?raw=true) | 1280 px, 30 min<br>![after-desktop-30min](https://github.com/danarrigo/grindset/blob/b19b8bf60af53b7e7d704b66bc441b48377e5ac3/.proof/fix-onboarding-sync-and-pairing/after-desktop-30min.png?raw=true) |
| | 390 px, None, dark<br>![after-mobile-none-dark](https://github.com/danarrigo/grindset/blob/b19b8bf60af53b7e7d704b66bc441b48377e5ac3/.proof/fix-onboarding-sync-and-pairing/after-mobile-none-dark.png?raw=true) |

### Checks
| Check | Command | Result |
|---|---|---|
| Analysis | `flutter analyze` | ✅ No issues, also on each of the nine commits |
| App tests | `flutter test` | ✅ 595 passed, 1 skipped |
| Extension, site and tool tests | `node --test extension/*.test.js test/site/*.test.mjs test/tool/*.test.mjs` | ✅ 68 passed |
| Database | The `database` job's SQL files on a local PostgreSQL 16 | ✅ All passed |
| Goldens | `git status` after the full run | ✅ Only the two onboarding goldens with the app picker changed |
| CI | `Verify and build` | ✅ Passed on `19da096`: https://github.com/danarrigo/grindset/actions/runs/51712775899 |

### Files changed
- `lib/ui/onboarding.dart` — the new wording, only when earned time is on
- `lib/app.dart` — tells the AI check when its dialog closed, passes on the rule as it was opened, and holds the focus length from Lock in until it starts
- `lib/app_controller.dart` — ignores a late yes, remembers settled pauses, bases quick edits correctly, and locks the timezone
- `lib/data/shared_state.dart` — sends the end of a settled pause first, and finds the revision an edit is based on
- `lib/platform/browser_bridge.dart` — keeps up to 10 tokens per origin and still reads the 1.14.0 format
- `lib/ui/home/settings_page.dart` — the timezone list is built once and reused
- `lib/ui/weekly_insights_panel.dart` — keeps the last report while loading and after an error
- `docs/strict-mode.md` — adds the timezone to the list for no earned time left
- `test/` — the new tests, the SQL check and the two goldens

### Check it yourself
1. Load the same unzipped extension folder in Chrome and Edge and pair both. Both keep blocking.
2. Ask the AI on a block screen and press Never mind while it thinks. The block screen stays.
3. Pause a synced session, go offline, end it and start a new one, then go online. The new session keeps running with no notice.
4. Open the timezone list in Settings, scroll, and wait a few seconds. It stays where you left it.

### Not verified & risks
- Not run on a real Windows PC, an Android phone, or in real browsers.
- The live cloud test was skipped: it runs only on `main` and needs keys. I read it, and nothing in it contradicts these changes.
- If someone goes back to 1.14.0 after this update, browsers paired per origin must pair again, because 1.14.0 cannot read the new list.
- A device remembers its last 50 settled pauses. With more than 50 pauses between two syncs, the old behaviour of fix 4 could return.
- A yes that arrives while the dialog is open still counts, even if the dialog closes a moment later while it is being saved.

### Decisions & assumptions
- One existing test expected the bug in fix 2: after Never mind, a late yes closed the block screen. I changed it to expect that the block screen stays and that Back to work still closes it.
- Fix 5 goes one step past the written rule. When the rule as opened matches an edit still waiting to upload, the save uses that edit's revision. Otherwise a third quick edit during one sync could still become a false conflict.
- Fix 7: an error from a failed reload stays up until a reload works, so the page does not jump on each retry.
- Fix 8 also covers the Android question about timer notifications, which comes between pressing Lock in and the breathing minute.
- Other bugs noticed: None.

### Links
- Branch: `fix/onboarding-sync-and-pairing`
- Commit: `19da096` (last code commit)
- CI: ✅ Passed on `19da096`: https://github.com/danarrigo/grindset/actions/runs/51712775899

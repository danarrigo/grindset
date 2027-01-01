# Proof: high-severity audit findings

**Verification level: 3, high risk.** All 11 items are implemented, and every check that ran on the final code passes. Four behaviours could not be tried on real devices or services; see "Not verified & risks".

## Tasks

| # | Task | Status | What changed |
|---|---|---|---|
| 1 | Sign out | ✅ | Signs out only this device. Strict mode refuses it, and the unlock pause asks first. |
| 2 | Remove a device | ✅ | The same two guards apply. |
| 3 | Earned time sync | ✅ | A newly joined device can no longer switch off earned time for an existing account. A late offline edit no longer replaces a newer one. |
| 4 | One device per sign-in | ✅ | Enforced on every path, including two requests at the same moment. |
| 5 | Writing as another device | ✅ | A sign-in can write only as its own device. Any active device can still undo study time. |
| 6 | AI passes | ✅ | A pass must match the app or site it was allowed for and start within 15 minutes of the check. |
| 7 | Windows address bar | ⚠️ | Text left in the bar no longer hides the real page, and full screen and app windows are read. The logic is tested; real browsers were not tried. |
| 8 | Windows browser discovery | ⚠️ | Done with one extra flag, because the requested change alone is invalid (see Decisions). Not run against a real Windows registry. |
| 9 | Windows block screen | ⚠️ | Follows you to the current virtual desktop, minimizes all of the app's windows, and no longer waits on administrator apps. It builds, but its behaviour was not tried. |
| 10 | Browser extension | ✅ | Tabs that do not report themselves are reported every 5 seconds while in use. No new permissions. |
| 11 | Android tracking | ⚠️ | Late stop events and clock changes are handled. The logic is tested; it was not tried on a phone. |

## Tests

- **Added:** 10 app tests, 3 extension tests, 7 Android tests, a new database test file, and new Windows address-bar cases.
- **Existing tests whose expected result changed:**
  - An AI check without minutes used to allow a pass and is now refused (item 6).
  - On Android, a stop more than 20 seconds late used to remove the app at once. It now does so when the next app opens (item 11).
  - A bar cleared before its site was ever read now reports the site on the page (item 7).
- **Existing tests where only the setup changed:** two database tests wrote as a device using another device's sign-in, one named the old form of a function, and the app tests' stand-in server and AI check gained the new fields.

## Checks

| Check | Result |
|---|---|
| Flutter analyze | ✅ No issues, here and in CI |
| Flutter tests | ✅ 934 passed, 1 skipped (also skipped before this change) |
| Windows address-bar test | ✅ All cases passed, here and in CI |
| Extension, site and tool tests | ✅ 85 passed |
| Database migrations and tests | ✅ All 15 test files passed, here and in CI |
| Two simultaneous device claims | ✅ The second was refused (one-off local check) |
| AI check server function | ✅ 19 requests behaved as expected (one-off local check with stand-in services) |
| Android builds and unit tests | ✅ Passed in CI; the 61 unit tests also passed here |
| Windows build, startup and installer | ✅ Passed in CI. The first run failed on a name clash, which was fixed. |

## Files changed

- **App:** sign-out panel, devices page, cloud sync, pass requests, Windows browser discovery
- **Server:** one new migration and the AI check function
- **Windows:** address-bar reading and the block screen
- **Extension:** background script
- **Android:** app blocker
- **Tests and CI:** matching tests, and one line that runs the new database test

## Check it yourself

1. Turn on strict mode and start a focus session. Try "Sign out" and "Remove from account": both should be refused.
2. Sign out on one device. The others should stay signed in.
3. On Windows, open a blocked site, press F11, and check that it is still blocked.
4. On Windows, type `about:blank` over a blocked site without pressing Enter, click the page, and check that it is still blocked.
5. Put Grindset on a second virtual desktop and open a blocked app on the first. The block screen should appear there.
6. Reload the extension and stay on a tab that was already open. Its time should keep counting.

## Not verified & risks

- **Real use on Windows, Android and in browsers** was not tried. Steps 3 to 6 cover most of it.
- **Nothing was deployed.** Apply the migration first, then deploy the AI check function, then release the app. The new app cannot save earned time without the migration, and the new function cannot save a pass for a named app or site without it.
- **Version 1.23.0 keeps working but keeps two gaps:** it can still overwrite newer earned time, and its AI passes are not tied to one app or site.
- **Clocks more than 15 minutes wrong:** an AI pass still works on that device but does not reach the others.
- **Lost earned time edits:** an edit that loses to a newer one is dropped without a message.
- **Administrator apps on Windows** can be covered but not minimized, unless Grindset also runs as administrator.
- **Small panes on Windows:** a page a quarter of the main page's size or less is treated as a side panel, so a very narrow split-view pane may not be recognised.

## Decisions & assumptions

- **Item 8:** according to the source of Wine, which reimplements Windows, the lookup rejects the requested flags unless "do not expand" is added. Using them alone could have stopped all browser detection, so that flag was added. The same source says the old code already handled these entries, so this finding may have been a false alarm.
- **Item 3:** an account counts as existing if any other device ever joined it. An offline edit still unsent when updating from 1.23.0 loses to the account's setting, because its age is unknown.
- **Item 6:** apps and sites that never sync get no pass on the server; the pass still works on the device.
- **Next release:** this changes synced behaviour, so the project's rules call for a minor version and a note to update all devices together.

## Links

- Branch: `fix/audit-high-findings`
- Commit checked: `de4367810a6191f56d5a8a50ca3a70d297cbbf42`
- PR: not opened (personal mode)
- CI: passed, https://github.com/danarrigo/grindset/actions/runs/53107645531

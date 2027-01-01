## Proof

**Level 2, Standard.** Seven small fixes in different parts of the app. All seven are done and the GitHub run passed. Several were not tried on a real device (see Not verified).

## Tasks

| # | Requirement | Status |
|---|---|---|
| 1 | A failed account deletion on the website signs out only the website | ✅ Done |
| 2 | `www.com` stays `www.com` in the app and the extension | ✅ Done |
| 3 | Sound from an app's own helper processes counts on Windows | ✅ Done |
| 4 | Strict mode with no earned time refuses a shorter unlock pause | ✅ Done |
| 5 | A failed Firefox access request no longer counts as granted | ✅ Done |
| 6 | Exporting over a longer file on Android cuts off the old end, or reports failure | ✅ Done |
| 7 | Weekly insights shows a plain sentence instead of internal error text | ✅ Done |

## Tests

| Fix | What the test covers | Fails without the fix? |
|---|---|---|
| 1 | Only this sign-in is ended after a failed deletion (existing test updated) | Yes |
| 2 | Both copies of the rule, and a `www.com` limit does not match YouTube | Yes, app and extension |
| 3 | 15 cases of which processes belong to an app | Yes: 4 cases fail when only the main process counts. This checks the decision, not the Windows audio code around it |
| 4 | Refused when shortening, allowed when lengthening (existing test updated) | Yes |
| 5 | 5 new pairing tests | Yes: 3 fail. The other 2 describe behaviour that was already right |
| 6 | 4 new tests: longer file, new file, file that cannot be cut, pipe | Yes: 2 fail when nothing is cut. Run here with a standalone compiler |
| 7 | The exact sentence (existing test tightened) | Yes |

One existing test expected the old behaviour for fix 4: it shortened the pause in strict mode with no earned time. It now expects a refusal.

Totals here: 934 Flutter tests passed and 1 skipped, 91 extension and tool tests passed, 75 website tests passed.

## Checks

| Check | Command | Result |
|---|---|---|
| Analysis | `flutter analyze` | No issues |
| Flutter tests | `flutter test` | 934 passed, 1 skipped |
| Extension, site tooling and tools | `node --test extension/*.test.js test/site/*.test.mjs test/tool/*.test.mjs` | 91 passed |
| Website | `npm ci`, `npm test`, `npm run build` in `site/` | 75 passed, build succeeded. The `website` job has no lint step |
| Native tests | `g++ -std=c++17 -Wall -Wextra` on both test files | Both passed |
| Android unit tests | GitHub `android` job | Passed (the sandbox cannot download the Android SDK) |
| GitHub run | `Verify and build` | Passed: release-plan, checks, website, database, android, windows. The release and main-only jobs were skipped |

## Files changed

- `site/lib/account.ts`: ends only the website's sign-in.
- `site/tests/account.test.ts`: expects that.
- `lib/core/activity.dart`: the `www.` rule in the app.
- `extension/policy.js`: the same rule in the extension.
- `extension/policy.test.js`: tests it.
- `test/rules_test.dart`: tests it.
- `windows/runner/activity_probe.cpp`: looks for sound from helper processes.
- `windows/runner/app_processes.h`: new, decides which processes belong to an app.
- `test/native/app_processes_test.cpp`: new, tests that decision.
- `.github/workflows/verify.yml`: runs the new native test.
- `lib/app_controller.dart`: guards the unlock pause like other strict actions.
- `test/unlock_pause_test.dart`: tests it.
- `extension/setup.js`: checks for access when the request fails.
- `extension/setup.test.js`: new pairing tests.
- `android/app/src/main/kotlin/app/grindset/ExportFile.kt`: cuts off the old end of the file.
- `android/app/src/test/kotlin/app/grindset/ExportFileTest.kt`: new tests.
- `lib/ui/weekly_insights_panel.dart`: the plain error sentence.
- `test/insights_profiles_health_panel_test.dart`: tests the sentence.

## Check it yourself

1. Sign in on two devices. Make an account deletion on the website fail (for example, drop the connection after signing in). Both devices should stay signed in.
2. Add a limit for `www.com`, then open youtube.com. It should not be blocked.
3. On Windows, join a call in Chrome or Discord and leave mouse and keyboard alone for more than 3 minutes. The time should keep counting.
4. Set an unlock pause, turn on strict mode, use up earned time, then choose a shorter pause. It should be refused.
5. In Firefox, pair the extension and decline access to websites. It should ask you to allow access and not pair.
6. On Android, export over an older, larger export file. The result should open as valid JSON.
7. The error sentence is hard to trigger by hand; the test covers it.

## Not verified & risks

- Fix 3 was not tried with real sound on a Windows PC. It compiles and the app starts and installs in GitHub, but nothing there plays audio.
- Fix 3 does not cover apps whose sound comes from a differently named program, such as apps built on Microsoft's embedded Edge (WebView2). It also misses a helper whose in-between parent process has already closed.
- Fixes 5 and 6 were not tried in a real Firefox or on a real phone or cloud storage app.
- Fix 6 changes only the fallback, as asked. A storage app that accepts the first, shortening way of opening but does not shorten is not covered.
- A limit already saved as just `com` (from typing `www.com` earlier) stays that way and still blocks every .com site until you delete it.
- Devices and extensions not yet updated still read `www.com` as `com`.

## Decisions & assumptions

- The error sentence is "Could not load recorded insights. Grindset tries again every minute.", which matches the existing once-a-minute refresh.
- The Windows address-bar comparison that also drops `www.` was left unchanged: a bare `com` can never be read from the address bar, so the mistake has no effect there. The website has no such code.
- Programs are compared by full file location, not just name, so a same-named program elsewhere does not count.
- No version numbers or release notes changed. When you release, check which version size `AGENTS.md` calls for, since fix 2 changes how a synced limit is read.

## Links

- Branch: `fix/audit-small-findings`
- Last code commit: https://github.com/danarrigo/grindset/commit/fe43ea89c335cdd282d9dec79376fe52561693cf
- PR: not opened
- GitHub run: https://github.com/danarrigo/grindset/actions/runs/53119056871

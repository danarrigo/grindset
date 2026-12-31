## ✅ Proof

**Verification level:** 3 High risk - database rules, sign-in sessions, strict mode, sync and native blocking code change.

### Tasks
| Task | Result |
|---|---|
| Strict mode and the unlock pause also hold when earned time has run out (stop tracking, reset, disconnect extension, delete account, browser without extension) | ✅ Done |
| Windows: a cleared or half-typed address bar hides a site for about 5 seconds at most | ✅ Done, not tried in a real browser |
| Android: apps in picture-in-picture and in the other split-screen pane stay blocked | ✅ Done, not tried on a phone |
| Extension: the blocked page follows rules and AI passes for the exact subdomain | ✅ Done |
| New database migration with tests, run in CI | ✅ Done, not applied to the hosted project |
| A focus session that waits no longer leaves a ghost session | ✅ Done |
| The old Lockin data folder is locked before it moves; a failed move is undone | ✅ Done |
| Quick wins: block dismissal, sign-in panel, focus profiles, device rename, site logos, reset and confirmation sign-out, CI gate, extension token, wake lock, old unlock reasons | ✅ Done |
| Docs, privacy page and FAQ text | ✅ Done |

### Tests
- App tests (Flutter): ✅ 924 passed, 0 failed, 1 skipped (the live cloud test, which needs credentials)
- Extension and tool tests: ✅ 82 passed. Website tests: ✅ 75 passed
- Database tests on PostgreSQL 16: ✅ all 14 files pass
- Address-bar logic: ✅ 68 cases pass. Android unit tests for both editions: ✅ pass in CI
- The new app and extension tests were also run with the fixes undone, and each fix had at least one test that failed.
- Two old tests expected a focus session to shut rules a profile left out. They now expect what this task asks for.

### UI changes
Text only: the privacy page (screenshots next to this file) and one FAQ answer (no screenshot).

### Checks
| Check | Command | Result |
|---|---|---|
| Analyzer | flutter analyze | ✅ |
| Website build | npm run build | ✅ |
| Windows build, startup and installer; Android builds | CI | ✅ |

### Links
- Branch: fix/audit-security-sync-blocking, code commit 21bdc49
- PR: none, as asked
- CI: ✅ https://github.com/danarrigo/grindset/actions/runs/52999415122

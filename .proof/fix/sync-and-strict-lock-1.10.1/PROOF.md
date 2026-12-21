## Proof

**Verification level:** 3 High risk - a migration that replaces a security trigger, sync upload behaviour and a strict-mode lock.

### Tasks
| Task | Result |
|---|---|
| Server: a re-sent AI pass the server already stores does nothing, even with no AI check linked to it | Done |
| App: a pass the server refuses stays on this device, stops retrying, and the rest of sync carries on | Done |
| App: any other pass upload error still fails the sync as before | Done |
| "Use saved edit" is refused while strict mode's earned-time lock holds, and works again once time is earned | Done |
| No false "Focus changed on another device" notice when two devices end the same paused session the same way | Done |
| Release 1.10.1: version bumped in the app, extension and site, and release notes added | Done |

### Tests
- Full Flutter suite - passing
- Every database test file the CI database job runs, after every migration in order - passing
- Extension, site and tool tests (node) - passing
- New tests added:
  - Database: a pass stored before checks were needed is sent again with "do nothing on conflict". There is no error, whether or not a free AI check exists, and no AI check is used up. Client roles still cannot run the trigger function. Without the new migration this test fails with the old "No AI check allowed this pass" error.
  - Sync: the server refuses one of two passes. The other one uploads, neither is left pending, both stay on the device, usage still uploads in the same sync, and the next sync doesn't send the refused pass again. This test fails without the fix.
  - Sync: a pass upload that fails for another reason (server unavailable) still fails the sync, and keeps the pass and usage pending. They upload on the next sync.
  - Cloud panel: with strict mode on and no earned time left, "Use saved edit" shows "Strict mode: you can't apply an offline edit while no earned time is left." and keeps the conflict. Once earned time exists, the same button applies the edit. This test fails without the fix.
  - Focus pause: two devices share one paused session and both end it after 15 minutes from the same revision. The second device's change is not applied, but it shows no notice, has nothing left pending, and keeps the 5 focused minutes in history. This test fails without the fix.
  - Focus pause: when the other device resumes instead, it still gets the notice.
- Totals: Flutter 423 passed, 0 failed, 1 skipped (the live cloud test, which needs hosted test accounts). Database 10 of 10 files passed. Node 49 passed.

### UI changes
None visible. Only the "Use saved edit" button's refusal case changed, which shows the existing error message. No goldens changed.

### Checks
| Check | Command | Result |
|---|---|---|
| Lint / types | `flutter analyze` (Flutter 3.47.9, Linux, with libgtk-3-dev, libx11-dev and libxi-dev installed) | No issues |
| Unit and widget tests | `flutter test` | 423 passed, 1 skipped |
| Database | Local Postgres 16: `test/sql/bootstrap.sql`, all 20 migrations in order, then the 10 `test/sql/*.sql` files from the workflow | All passed |
| Extension / site / tool | `node --test extension/*.test.js test/site/*.test.mjs test/tool/*.test.mjs` | 49 passed |
| CI | "Verify and build" on push of `735c2f7` | Passed: checks, database, website, android and windows. Release jobs skipped as expected on a branch |

### Files changed
- `supabase/migrations/202612210001_pass_retry.sql` - new migration that replaces the AI pass trigger so a re-sent pass the server already stores is let through to "do nothing". Every other check is unchanged and client roles still can't run the function.
- `test/sql/ai_pass_grants.sql` - test for the case above, plus a check that the function is still locked down.
- `lib/data/cloud_sync.dart` - if a batch of passes is refused, retry them one by one. Refused ones are marked done locally, and any other error still stops the sync.
- `test/cloud_sync_test.dart` - fake server can refuse or fail pass uploads, plus the two new sync tests.
- `lib/app_controller.dart` - the earned-time check is now public (`requireEarnedUnlocked`), with no change in behaviour.
- `lib/ui/cloud_panel.dart` - "Use saved edit" runs the earned-time check at both places it checked strict mode.
- `test/cloud_panel_test.dart` - widget test for the refused and then allowed saved edit.
- `lib/data/shared_state.dart` - a refused focus change whose value matches the confirmed one is dropped quietly, with no notice and no history trim.
- `test/focus_pause_test.dart` - two-device paused-session tests.
- `pubspec.yaml`, `extension/manifest.json`, `site/latest.json`, `docs/releases/v1.10.1.md` - version 1.10.1 and its notes.

### Check it yourself
1. Check out `fix/sync-and-strict-lock-1.10.1` and run `flutter analyze` and `flutter test`. You should see no issues and all tests passing (one skipped).
2. Start a local Postgres and run the workflow's database steps. Every file should print its "checks passed" line, including "AI pass grant checks passed."
3. In the app with strict mode on and 0 earned minutes left, open a saved offline edit and press "Use saved edit". You should see the strict-mode message, and the edit is not applied.

### Not verified & risks
- **Apply the server change before releasing.** The new migration `202612210001_pass_retry.sql` must be applied to the hosted Supabase project before `chore: release 1.10.1` reaches `main`. The release's "Hosted migrations" job will fail otherwise. It was only run against local Postgres here.
- Not tested against the hosted project or on real devices. The live cloud sync test was skipped because it needs hosted test accounts.
- Security trade-off: a re-sent pass with an id the server already has skips the AI-check lookup. This can't add or lengthen a pass. Clients can only insert into `ai_passes` (no update), so the insert always does nothing or fails on the duplicate.
- A pass refused before this fix, and still pending on a device, will be marked done there on the next sync and never reach other devices. That is the intended behaviour.
- The 1.10.1 build number is `+1`, like every earlier release, because CI sets the real build number from the run number.

### Decisions & assumptions
- The saved-edit widget test is in `test/cloud_panel_test.dart`, next to the existing "Use saved edit" strict-mode test, not in `strict_mode_test.dart`.
- Only the two strict-mode calls in "Use saved edit" changed. The earned-time lock only applies with strict mode on, and the unlock pause only with it off, so the unlock-pause flow is unaffected. "Keep confirmed" never calls the check.
- Focus values are compared with a small deep-equality helper over the decoded JSON, to avoid adding a dependency.
- `dart format` would also reformat unrelated parts of several files (the repo isn't fully formatted), so only the new or changed lines were formatted.

### Links
- Branch: `fix/sync-and-strict-lock-1.10.1`
- Commits: `5f38ca1` fix (AI pass), `c12333b` fix (saved edit), `63b3be5` fix (focus notice), `735c2f7` chore: release 1.10.1
- PR: none (to be opened from your account)
- CI: passed - https://github.com/danarrigo/grindset/actions/runs/50770560821

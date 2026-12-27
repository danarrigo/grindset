## Proof

**Verification level:** 3 High risk - it changes synced data, and it deletes data.

### Tasks

| Task | Result | What was done |
| --- | --- | --- |
| 1. Only use after an app was added counts | Done | In the Instagram example the 20 minutes stay 20, and the other blocked apps stay open. Rules saved before this version still count the whole day. |
| 2. Adding never changes the minutes left | Done | An app that was already covered stays covered. Removing and adding again starts anew. Renaming, limits, times and focus profiles keep the moment. A moment in the future becomes now. |
| 3. Saved and synced with the rule | Done | The new optional key is `counted_from`: one time per app or site. Times older than two days are left out at the next edit. The editor, the onboarding starters and the browser popup all get it. |
| 4. Everything else as before | Done | Daily limits still count the whole day, which is tested. The code for strict mode, the unlock pause, `isStricter` and Weekly insights was not touched. Two small conflict details are listed under decisions. |
| 5. Server accepts only the new key | Done | Unknown apps, bad times and any other new key are refused. The real 1.17.0 code read such a rule and dropped the key on saving, with no error and no conflict. |
| 6. Nightly deletion after 30 days | Done | It runs at 19:17 UTC and only touches `usage_intervals`. Without pg_cron, only the schedule is skipped. Signed-in clients can neither run it nor delete rows. |
| 7. Privacy page and docs | Done | One new sentence and a new "Last updated" date on the privacy page. Three sentences in two docs files were corrected. |
| 8. Tests | Done | Every case you listed is tested. |

### Tests

- **23 new app tests.** They cover all your cases for A, the browser popup, an app covered twice, a slow clock, and an offline edit that conflicts.
- **On the old code, 21 of the 23 fail, as they should.** The other two protect things that already worked: a page of an already covered site, and a change on one device that must not cause an upload.
- **Database tests.** There is one new file for the deletion, and more cases for the new key. Both fail without the new migrations.
- **Totals:** 736 app tests passed and 1 was skipped (713 passed before). Also passed: 66 website tests, 76 extension and tool tests, and all 12 database test files.
- **Older tests changed:** four test files added a rule after the use they counted. Their rules are now added earlier; what they expect is unchanged.

### Checks

| Check | Command | Result |
| --- | --- | --- |
| Code analysis | `flutter analyze` | No issues |
| App tests | `flutter test`, in two halves side by side | Passed, 1 skipped (the live test) |
| Database tests on postgres:16 | The `database` job's steps | All 12 passed |
| Deletion on Supabase's own Postgres 17 image with pg_cron 1.6.4, on this machine | All migrations, then the deletion test | Passed; the job was scheduled. Set to every 5 seconds for a check, it deleted a 39-day-old row and kept a recent one. |
| Website | `npm test`, `npm run build` | Passed; the built privacy page has the new sentence |
| Extension and tools | `node --test` | Passed |
| CI on the last code commit | `Verify and build` | Success |

### Files changed

- **App:** `lib/core/activity.dart`, `lib/app_controller.dart`, `lib/data/shared_state.dart`, `lib/data/cloud_sync.dart`
- **Server:** `202612270001_rule_counted_from.sql` and `202612270002_delete_old_usage.sql` in `supabase/migrations/`
- **Texts:** `site/app/privacy/page.tsx`, `docs/shared-sync.md`, `docs/data-controls.md`
- **Tests:** five app test files, `test/sql/shared_state.sql`, the new `test/sql/delete_old_usage.sql`, and one line in `.github/workflows/verify.yml` to run it

### Check it yourself

1. Use an app that no rule covers for a few minutes, and have some earned minutes left.
2. Add a rule for that app. The minutes left on the Focus page should stay the same.
3. Use the app for 2 more minutes. The minutes left should drop by 2.
4. Sync a second updated device. It should show the same number.
5. After applying the migrations, open Cron in the Supabase dashboard. There should be one job, `delete-old-usage`, at `17 19 * * *`. After 19:17 UTC, no row in `usage_intervals` should have ended more than 30 days ago.

### Not verified & risks

- **Order:** apply `202612270001`, then `202612270002`, and only then release the app. A new app on a server without the first migration cannot sync rules. The deletion does not depend on the app version.
- **The first run cannot be undone.** It deletes all usage older than 30 days at once. Make a backup first if you want to keep it.
- **Update all devices together.** A device on 1.17.0 still counts the whole day, so it can show fewer minutes. If it edits a rule, the whole day counts again on all devices.
- **Database size:** deleting frees space for new rows, but the reported size may not shrink.
- **Clocks that stay wrong:** devices with clearly different clocks can still show different minutes for a while.
- **Not run:** the hosted project was never contacted, and nothing was tried on a real phone or PC. The live cloud test only runs on `main`. I read it: nothing in it needs to change, but its rule will now carry the new key, so it fails until the first migration is applied.

### Decisions & assumptions

- A replacement for an app the same rule already covered, such as `m.youtube.com` for `youtube.com`, keeps the old moment.
- A moment more than one minute in the future is corrected once and synced. With an account, the server's time is used too, so a slow device cannot spoil a right moment. A device whose own clock is still fast keeps its moment until its clock is right.
- If two devices make that correction, the second one gives way without asking the user.
- "Use saved edit" on a conflict counts newly added apps from that tap, because the edit was not in use before.
- A difference in moments alone never turns an edit into a conflict.
- Deleting usage directly was already forbidden for clients by an earlier migration, so only a test was added.
- **Suggestions:** release this as a minor version, and say in the notes that all devices should update together and that the privacy page changed.

### Links

- Branch: https://github.com/danarrigo/grindset/tree/fix/new-rule-minutes-and-old-usage
- Commit A: https://github.com/danarrigo/grindset/commit/720f8dd9ecfb8ba0d741ef95f0fad5085cf6a1f9
- Commit B, the last code commit: https://github.com/danarrigo/grindset/commit/be82e35f0ab5d5c48842adfa7ff25b51821bc506
- Migrations: [new key](https://github.com/danarrigo/grindset/blob/be82e35f0ab5d5c48842adfa7ff25b51821bc506/supabase/migrations/202612270001_rule_counted_from.sql), [deletion](https://github.com/danarrigo/grindset/blob/be82e35f0ab5d5c48842adfa7ff25b51821bc506/supabase/migrations/202612270002_delete_old_usage.sql)
- CI: success, https://github.com/danarrigo/grindset/actions/runs/52089358938

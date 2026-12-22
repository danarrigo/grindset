## ✅ Proof

**Verification level:** 3 High risk - synced rule data, a database migration and the shared code that decides what is blocked.

### Tasks
| Task | Result |
|---|---|
| A rule can have a second daily limit for Saturday and Sunday (account timezone, account day) | ✅ Done |
| Blocking uses the limit of the current day | ✅ Done |
| Strict mode treats raising either limit, adding a weekend limit above the daily one, or removing one below it as loosening | ✅ Done |
| Warnings (near budget, "closes in", re-arming after a raise) use the limit of the day; a break or AI pass ending after midnight uses the new day's limit | ✅ Done |
| Fix: a daily limit met only after midnight is no longer announced today | ✅ Done |
| Weekly insights compare each day with that weekday's limit; panel says "your current budgets" | ✅ Done |
| Rules page bar and "left today" use today's limit | ✅ Done |
| Conflict review shows "Daily budget: 30 min (120 min on weekends)" | ✅ Done |
| Rule editor: "Different on weekends" box, day labels, weekend row (30 min, 1 hr, 2 hr, Custom), starts at 2 hr, sentence "(2 hr on weekends)" | ✅ Done |
| Browser popup: shows and changes today's limit, asks "How long a day on weekends?" / "on weekdays?", confirms with the days | ✅ Done |
| Server accepts `weekend_minutes` (1 to 1440 whole minutes, next to a numeric daily limit), refuses anything else with "Invalid weekend budget" | ✅ Done |
| The weekend limit survives saving, the sync queue, receiving, an offline conflict, the export and Add desktop coverage; removing it removes it everywhere | ✅ Done |

### Tests
- Limit of the day on Friday, Saturday, Sunday and Monday (30 / 120 min, Asia/Jakarta); Friday 23:30 UTC counts as Saturday in Jakarta; Friday evening's time does not count on Saturday — ✅ passing
- Every strict-mode case in both directions (raise / lower weekday, raise / lower weekend, add above / below, remove above / below, remove all limits, 30+120 ↔ 60) — ✅ passing
- Stored form: key present only when set, round trip, refused when 0, negative, without a daily limit, a string or a fraction — ✅ passing
- Warnings on weekdays and weekends; near midnight Friday→Saturday and Sunday→Monday; 23:59:30 with 1 minute left announces nothing; a break and an AI pass ending after midnight meet the new day's limit — ✅ passing
- In the running app (Android): warning on a weekday at the weekday limit, on Saturday at the weekend limit, and again after the weekend limit is raised (this test fails if re-arming uses the weekday limit) — ✅ passing
- Weekly insights across a weekend (Friday and Sunday over, Saturday under) — ✅ passing
- Rule editor: tick, choose, Custom, equal values saved as one limit, untick both ways, reopen (choice and Custom), invalid values 0 / 1441 / empty stop the save, screen-reader labels for all eight chips and both Custom fields, 320 px and 390 px with 200% text — ✅ passing
- Rules page card on a Saturday (1 hr 40 min left of 2 hr) and a Monday (10 min left of 30) — ✅ passing
- Browser: `siteStatus` and `limitSite` on a Saturday and a weekday, Friday 23:30 UTC in Jakarta, equal limits collapse, no `days` without a weekend limit — ✅ passing
- Popup texts for weekends, weekdays, no weekend limit and unknown answers — ✅ passing
- Sync: queued with the key, received with a new value, removed from another device, removed here (nothing sent), offline conflict kept and applied; conflict review text and "Use saved edit" — ✅ passing; export keeps it — ✅ passing
- SQL through `apply_shared_changes`: accepts 30 with 120, a null weekend limit and none; refuses "120", 0, 1441, 12.5, -5, true, a weekend limit with no daily limit and with a null one — ✅ passing (and the SQL test fails without the new migration)
- One existing test changed: "a daily limit is new at midnight" expected the old announcement past midnight; it now expects none, and an announcement when the limit falls before midnight.
- Totals: Flutter 562 passed, 0 failed, 1 skipped (pre-existing skip); JavaScript 68 passed, 0 failed; SQL 10 of 10 files passed.

### UI changes
Rule editor, phone width (390 px):

| Before | After, unticked | After, ticked | After, Custom |
|---|---|---|---|
| ![](https://github.com/danarrigo/grindset/blob/22ab8223f5a437916d385c1e1db1cfb936c37340/.proof/feat-weekend-limit/editor-390-before.png?raw=true) | ![](https://github.com/danarrigo/grindset/blob/22ab8223f5a437916d385c1e1db1cfb936c37340/.proof/feat-weekend-limit/editor-390-unticked.png?raw=true) | ![](https://github.com/danarrigo/grindset/blob/22ab8223f5a437916d385c1e1db1cfb936c37340/.proof/feat-weekend-limit/editor-390-ticked.png?raw=true) | ![](https://github.com/danarrigo/grindset/blob/22ab8223f5a437916d385c1e1db1cfb936c37340/.proof/feat-weekend-limit/editor-390-custom.png?raw=true) |

Rule editor, desktop width (1280 px):

| Before | After, unticked | After, ticked | After, Custom |
|---|---|---|---|
| ![](https://github.com/danarrigo/grindset/blob/22ab8223f5a437916d385c1e1db1cfb936c37340/.proof/feat-weekend-limit/editor-1280-before.png?raw=true) | ![](https://github.com/danarrigo/grindset/blob/22ab8223f5a437916d385c1e1db1cfb936c37340/.proof/feat-weekend-limit/editor-1280-unticked.png?raw=true) | ![](https://github.com/danarrigo/grindset/blob/22ab8223f5a437916d385c1e1db1cfb936c37340/.proof/feat-weekend-limit/editor-1280-ticked.png?raw=true) | ![](https://github.com/danarrigo/grindset/blob/22ab8223f5a437916d385c1e1db1cfb936c37340/.proof/feat-weekend-limit/editor-1280-custom.png?raw=true) |

Rule editor, dark:

| Before | After, ticked |
|---|---|
| ![](https://github.com/danarrigo/grindset/blob/22ab8223f5a437916d385c1e1db1cfb936c37340/.proof/feat-weekend-limit/editor-390-dark-before.png?raw=true) | ![](https://github.com/danarrigo/grindset/blob/22ab8223f5a437916d385c1e1db1cfb936c37340/.proof/feat-weekend-limit/editor-390-dark-ticked.png?raw=true) |

Rule card with 30 min on weekdays and 2 hr on weekends, 20 min used:

| Saturday | Monday |
|---|---|
| ![](https://github.com/danarrigo/grindset/blob/22ab8223f5a437916d385c1e1db1cfb936c37340/.proof/feat-weekend-limit/rule-card-saturday.png?raw=true) | ![](https://github.com/danarrigo/grindset/blob/22ab8223f5a437916d385c1e1db1cfb936c37340/.proof/feat-weekend-limit/rule-card-weekday.png?raw=true) |

Browser popup, Change on a rule with a weekend limit (the "before" is the current extension given the new answer: it keeps working and asks the old question):

| Before | After, Saturday | After, weekday |
|---|---|---|
| ![](https://github.com/danarrigo/grindset/blob/22ab8223f5a437916d385c1e1db1cfb936c37340/.proof/feat-weekend-limit/popup-weekend-before.png?raw=true) | ![](https://github.com/danarrigo/grindset/blob/22ab8223f5a437916d385c1e1db1cfb936c37340/.proof/feat-weekend-limit/popup-weekend-after.png?raw=true) | ![](https://github.com/danarrigo/grindset/blob/22ab8223f5a437916d385c1e1db1cfb936c37340/.proof/feat-weekend-limit/popup-weekday-after.png?raw=true) |

- Editor: a "Different on weekends" box under the limit choices; ticked, "Monday to Friday" and "Saturday and Sunday" label two rows, and the sentence names both limits.
- Rules page: the bar and "left today" follow the limit of the day.
- Popup: the question and the confirmation name the days being changed.
- No recording: screenshots were rendered from widget tests; the interactions are covered by the widget tests above.

### Checks
| Check | Command | Result |
|---|---|---|
| Lint and typecheck | `flutter analyze` | ✅ No issues |
| Flutter tests | `flutter test` | ✅ 562 passed, 1 skipped |
| Extension, site and tool tests | `node --test extension/*.test.js test/site/*.test.mjs test/tool/*.test.mjs` | ✅ 68 passed |
| Database | bootstrap, every migration, then each `test/sql` file in the order of the CI `database` job, on local PostgreSQL 16 | ✅ 10 of 10 passed |
| CI | GitHub workflow "Verify and build" | ✅ passed (see Links) |

The server check is the newest definition copied unchanged except for these lines (diff of the function in `202612180001_audit_hardening.sql` against `202612220001_weekend_limits.sql`):

```diff
-    if value - array['id','name','sources','daily_minutes','schedules','earned_block'] <> '{}'::jsonb
+    if value - array['id','name','sources','daily_minutes','weekend_minutes','schedules','earned_block'] <> '{}'::jsonb
@@ after the daily_minutes check @@
+    if value->'weekend_minutes' is not null and value->'weekend_minutes'<>'null'::jsonb then
+      if pg_catalog.jsonb_typeof(value->'daily_minutes') is distinct from 'number'
+         or pg_catalog.jsonb_typeof(value->'weekend_minutes') <> 'number'
+         or length(value->>'weekend_minutes') > 4
+         or (value->>'weekend_minutes') !~ '^[0-9]+$'
+         or (value->>'weekend_minutes')::integer not between 1 and 1440 then
+        raise exception 'Invalid weekend budget';
+      end if;
+    end if;
```

### Files changed
- `lib/core/activity.dart` — the weekend limit on a rule, `isWeekend` and the one helper (`minutesOn`) that says which limit applies; blocking and strict mode use it.
- `lib/core/block_warning.dart` — "closes in" warnings use the limit of the day; no announcement for a limit met after midnight.
- `lib/core/budget_warning.dart` — near-budget warnings use today's limit.
- `lib/core/weekly_insights.dart` — each day is compared with its own limit.
- `lib/app_controller.dart` — re-arming warnings, `siteStatus` (today's limit, `days`) and `limitSite` (changes only today's limit).
- `lib/ui/rule_editor.dart` — the weekend box, day labels, second row and Custom field, sentence.
- `lib/ui/home/rules_page.dart` — the bar uses today's limit.
- `lib/ui/weekly_insights_panel.dart` — "your current budgets".
- `lib/ui/cloud_panel.dart` — conflict review names both limits.
- `extension/popup-view.js`, `extension/popup.js` — question and confirmation name the days.
- `supabase/migrations/202612220001_weekend_limits.sql` — server accepts and checks `weekend_minutes`.
- Tests: `test/weekend_limit_test.dart` (new), `test/block_warning_test.dart`, `test/browser_bridge_test.dart`, `test/cloud_panel_test.dart`, `test/insights_profiles_health_panel_test.dart`, `test/rule_editor_test.dart`, `test/shared_state_test.dart`, `test/storage_test.dart`, `test/widget_test.dart`, `extension/popup.test.js`, `test/sql/shared_state.sql`.

### Check it yourself
1. Apply `202612220001_weekend_limits.sql` to a test database, then install this build on two devices.
2. Open Rules, edit a rule with "After a daily limit", tick "Different on weekends". You should see "Monday to Friday" and "Saturday and Sunday" rows, 2 hr chosen, and the sentence "after 30 min a day (2 hr on weekends)".
3. Save, and open it on the other device: the box is ticked with the same value. On a Saturday the card counts down from 2 hr; on a weekday from 30 min.
4. In the browser, on the limited site, open the Grindset popup and choose Change: it asks "How long a day on weekends?" on a weekend, "on weekdays?" otherwise, and only that limit changes.

### Not verified & risks
- The migration has not been applied to the hosted Supabase project (out of scope; the owner applies it). Until it is, the server refuses a rule with a weekend limit, so that rule does not reach the other devices.
- Older app versions: a device that has not updated uses the weekday limit on weekends too, and drops the weekend limit from the account when a rule is edited there. This is accepted; all devices should update together.
- An older browser extension keeps working (it ignores `days`); its question and confirmation then do not name the days, and Change sets the limit for today.
- Not tested on real Windows or Android hardware, nor in a real browser with the extension installed; the popup screenshots use the real popup page in Chromium with a fake browser API.
- Strict mode now also refuses raising the weekend limit while locked (intended), so a weekend limit cannot be raised during Lock hours or a focus session.

### Decisions & assumptions
- Changing a limit from the popup so it equals the other one saves a single daily limit, as the editor does.
- A weekend limit has no upper bound in the app's model, like the daily one; the editor, the browser endpoint and the server keep it within 1 to 1440.
- Screen readers: each chip in the two rows carries its days ("2 hr, Saturday and Sunday"), and the Custom fields are "Minutes a day, Monday to Friday" and "Minutes a day, Saturday and Sunday". With one row nothing changes.
- When a break or AI pass ends just after midnight, the new day's limit is checked against the time used since midnight (as before); a limit reached after midnight is not announced at all, per the task.
- The weekday Custom field keeps its old label "Minutes a day" until the weekend box is ticked.

### Links
- Branch: `feat/weekend-limit`
- Commit: `5583a03` (change), `22ab822` (screenshots)
- CI: ✅ "Verify and build" passed on `22ab822` (same code as `5583a03`, whose run was cut short by the next push): checks, database, website, Windows and Android jobs green; live-cloud and release jobs skipped as on any branch — https://github.com/danarrigo/grindset/actions/runs/51059517824
- The final commit `chore: remove proof files` only deletes `.proof/`; its CI run is reported in the hand-back message.

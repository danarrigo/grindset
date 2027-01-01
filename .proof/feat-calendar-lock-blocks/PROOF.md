## ✅ Proof

**Verification level:** 3 High risk - it touches blocking, strict mode, cloud sync, a database migration and a large new screen.

**Plan:** handed to a cloud agent by the scheduled brief.

### Tasks
| Task | Result |
|---|---|
| Lock hours understand weekly blocks, one-off dates and skipped dates, including blocks over midnight | ✅ Done |
| Blocks and skips are saved, exported and synced; older versions keep working with the weekly blocks | ✅ Done |
| Offline conflict review lists weekly, one-off and skipped blocks | ✅ Done |
| New database migration and wider SQL tests | ✅ Done (not applied to the hosted project) |
| Strict mode and the unlock pause refuse skipping, shortening or deleting locked time, and allow adding or widening | ✅ Done |
| Block warnings and "Lock hours until" follow the full schedule | ✅ Done |
| Full-screen calendar replaces the dialog, from Rules and from onboarding | ✅ Done |
| Drag to create, move and resize; tap to edit or delete; "This day only" or "Every week" | ✅ Done |
| Week view from 640 px wide, three days under a week strip on phones | ✅ Done |

### Tests
- Schedule rules: skips, one-off dates, midnight, timezones, clock changes, pruning, strict-mode coverage - ✅ passing
- Saving, syncing between two devices, and values from older versions - ✅ passing
- Calendar: drag, hold-drag on touch, resize, edit, delete, both scopes, week navigation, off state, and layouts from 320 to 1280 px at normal and double text size - ✅ passing
- Database checks on a local PostgreSQL 16, all 15 files in CI's order - ✅ passing
- Totals: 981 passed, 0 failed, 1 skipped (the live cloud test, which needs real accounts). Extension, site and tool tests: 91 passed.

### UI changes
| | Before | After |
|---|---|---|
| Desktop | ![before](before-desktop.png) | ![after](after-desktop.png) |
| Mobile | ![before](before-mobile.png) | ![after](after-mobile.png) |

Also: edit ([desktop](after-desktop-edit.png), [mobile](after-mobile-edit.png)), scope question ([desktop](after-desktop-scope.png), [mobile](after-mobile-scope.png)), off ([desktop](after-desktop-off.png), [mobile](after-mobile-off.png)), dark ([desktop](after-desktop-dark.png), [mobile](after-mobile-dark.png)).

Recording of creating and moving a block: [drag-edit-flow.gif](drag-edit-flow.gif)

### Checks
| Check | Command | Result |
|---|---|---|
| Analyze | `flutter analyze` | ✅ No issues |
| App tests | `flutter test`, in 4 shards | ✅ 981 passed, 1 skipped |
| SQL tests | `psql -f` for every migration and SQL test | ✅ 15 of 15 |
| Extension, site and tool tests | `node --test` | ✅ 91 passed |

### Files changed
- `lib/core/activity.dart` - the schedule model and the strict-mode comparison
- `lib/core/block_warning.dart`, `lib/app_controller.dart` - blocking, warnings and saving use the full schedule
- `lib/data/local_store.dart`, `lib/data/shared_state.dart` - store, export and sync one-off blocks and skips
- `lib/ui/lock_hours_page.dart`, `lib/ui/lock_week_grid.dart` - the calendar; `lib/ui/focus_hours_dialog.dart` is removed
- `lib/ui/schedule_editor.dart` - day chips and time buttons split out for reuse
- `lib/ui/cloud_panel.dart`, `lib/app.dart`, `lib/ui/home/rules_page.dart`, `lib/ui/onboarding.dart` - conflict text and entry points
- `supabase/migrations/202701020001_lock_blocks.sql` - the server accepts and checks the new fields
- `test/` - updated and new tests

### Check it yourself
1. Open **Rules > Lock hours**, turn it on and drag over an empty time. Choose weekly or one-off, then **Add**.
2. Drag a weekly block to another time and choose **This day only**. Go to the next week: the block is back at its usual time.
3. With strict mode on and Lock hours active, delete a day of a block and press **Save**. It is refused and the page stays open.

### Not verified & risks
- Not run on a real Windows PC or Android phone. Drag and touch were only tested with simulated input.
- The migration must be applied before a release, or the server will refuse schedules with one-off blocks or skips.
- **An older version that edits Lock hours removes one-off blocks and skipped dates on every device**, because it does not send them. Until updated, it also ignores them: it keeps locking skipped dates and does not lock one-off dates. All devices should update together.
- Edits are lost when you go back without saving, as in the old dialog.

### Decisions & assumptions
- Turning Lock hours off and saving removes one-off blocks and skips, as the brief says. The off state warns about it.
- Changing the weekdays of a weekly block applies to every week without asking, since it has no single-day meaning.
- Moving one day of a weekly block with "Every week" swaps only that weekday; a time change applies to all its days. "Every week" on delete removes the whole block.
- Skipped dates stay skipped when a weekly block's times change.
- On touch, hold then drag, so that a swipe still scrolls.
- A one-off block that is already over is refused.
- A new setup starts with an empty calendar, not Mon-Fri 9 to 5.
- Possible follow-ups: ask before discarding edits, and show skipped dates with a way to restore them.

### Links
- Branch: `feat/calendar-lock-blocks`
- PR: none, as asked

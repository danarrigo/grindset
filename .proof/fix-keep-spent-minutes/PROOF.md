## ✅ Proof

**Verification level:** 3 High risk - shared code that decides what is blocked and must give the same answer on every device.

### Tasks
| Task | Result |
|---|---|
| Deleting a rule and making it again the same day gives no minutes back, also twice in a row with strict mode on | ✅ Done |
| The same when an app is taken out of a rule and put back, or the rule only tracks for a while | ✅ Done |
| A new rule id or name, or a page of the same site (m.youtube.com for youtube.com), gives nothing back | ✅ Done |
| An app that was in no rule today still counts from now | ✅ Done |
| On a later day in the account's timezone, it counts from now | ✅ Done |
| Deleted on one device and added again on another after syncing: nothing comes back, with no new synced field or database change | ✅ Done |
| Applying a saved offline edit follows the same memory | ✅ Done |
| Wrong clocks, old entries, unreadable saved data and a device reset are handled | ✅ Done |
| AI time for one Windows program opens the service's other Windows programs until it ends (League of Legends, Minecraft) | ✅ Done |
| Time in those programs costs no earned minutes on any device, but still fills daily limits | ✅ Done |
| Still one stored and uploaded pass per AI answer | ✅ Done |
| Websites, Android apps, study periods and programs outside the catalog are not opened by it | ✅ Done |
| The notice before a pass ends is right for the other programs | ✅ Done |

### Tests
- Refunds: strict mode twice, midnight in Jakarta, restart, wrong clock, unreadable data, conflicts and a two-device sync round trip - ✅ passing
- AI time: both League programs in both directions, Minecraft, daily limits, a second device, and what must stay closed - ✅ passing
- New tests added: 25. 17 failed on the old code. The other 8 passed there too: 3 check that nothing extra opens or goes uncounted, and 5 check that unreadable saved data breaks nothing.
- Existing tests changed: 2, the ones named in the task. They now expect the original moment, and both failed on the old code.
- Totals: 791 passed, 0 failed, 1 skipped (a live sign-in test that needs real accounts)

### Checks
| Check | Command | Result |
|---|---|---|
| Code analysis | `flutter analyze` | ✅ No issues |
| Full test suite | `flutter test`, run in three parts | ✅ 791 passed, 1 skipped |
| Extension, site and tool tests | `node --test ...` | ✅ 76 passed |
| Windows address text test | `g++ ...` as in CI | ✅ Passed |
| CI: checks, database, website, Android and Windows builds | Verify and build | ✅ Passed |

### Files changed
- `lib/core/activity.dart` - works out what stopped counting today and which moment an app gets when it comes back
- `lib/data/shared_state.dart` - keeps that memory on the device whenever rules change, here or through sync
- `lib/app_controller.dart` - uses the memory when rules are saved or deleted, and applies AI time to a service's Windows programs
- `lib/core/service_catalog.dart` - lists which programs an AI pass opens
- `test/earned_time_test.dart`, `test/shared_state_test.dart`, `test/cloud_sync_test.dart`, `test/block_warning_test.dart` - new and updated tests
- `README.md`, `docs/shared-sync.md`, `docs/strict-mode.md` - corrected the sentences that became false

### Check it yourself
1. Earn some minutes, use most of them on YouTube, then delete its rule and add it again. The minutes left should be the same as before.
2. With no earned minutes left and both League of Legends programs in a rule, ask the AI for time from the client. The match should open too, and both should close when the time ends.

### Not verified & risks
- Not tried by hand in a real Windows or Android app, with the real games, or against the hosted server. Sync was tested with the fake server.
- **One refund remains:** replacing a narrow address with a wider one (m.youtube.com with youtube.com) starts the wider one from now, so time spent on the narrow one comes back. This was already so. Closing it with one moment per source would charge for use that was never in a rule.
- Use between removing an app and adding it again the same day also counts, because the original moment returns.
- A device that syncs a deletion the next day remembers it as stopped that day.
- The memory is per device. A device that never had the rule cannot know it, and one still on 1.18.0 can still refund minutes and counts time in the other programs. Update all devices together.

### Decisions & assumptions
- Adding a second rule for an app that already counts now takes over its moment. Otherwise adding the new rule before deleting the old one gave the same refund.
- The local setting is `stopped_counting`. The first sign-in, which can drop a duplicate local rule, uses it too.
- One stored pass is expanded to the service's programs when minutes are worked out. Study periods never go through that step.
- The end of a pass is announced once, not once per program. If two passes cover a program, the later end counts.
- The same rule applies to every catalog service with several Windows programs, such as Outlook, Teams, Xbox, WeChat, Steam and the Riot Client.
- Turning earned time off and on again has a similar refund effect. It was out of scope and is unchanged.

### Links
- Branch: `fix/keep-spent-minutes`
- Commit: `1c62191e1394ba7b10c27e5dbb351988889c9ab2` (the change itself; the later commits only add and remove this proof)
- CI: ✅ passed on that commit - https://github.com/danarrigo/grindset/actions/runs/52541844081

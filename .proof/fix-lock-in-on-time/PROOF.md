## Proof

**Verification level:** 2 Standard - a small change in behaviour with no screen changes, so tests and the full build, without screenshots.

A session from **Lock in** now counts from one minute after the calm minute began, even if the phone slept. The phone is also asked to stay awake for that minute. All checks pass. It has not been tried on a real sleeping phone.

### Tasks

| Task | Result |
|---|---|
| 1. The phone stays awake for the calm minute | Done. Android is asked once per Lock in, for at most 90 seconds. Cancel ends it at once, pressing again reuses the same lock, Windows does nothing, and Lock in still works if the request fails. The lock itself was built, but not watched on a phone. |
| 2. A minute that ends late counts from one minute after the press | Done. If the whole session has passed, it is saved as finished, counts as focus today, earns minutes, and the Focus page shows "Focus done". |
| 3. The start is never in the future | Done. If the clock went back, the session starts now. A session already running is left alone, and other ways of starting still start now. |
| 4. Tests | Done. 11 new tests; 6 fail on the old code. The other 5 guard behaviour that was already right. No Kotlin test, because the Android part only passes the request on to the system. |
| 5. Docs | Done. I found no sentence in docs/ that became wrong, so nothing changed there. |

### Tests

New tests that fail on the old code:
- The minute ends 25 minutes late: a 50-minute session has 25 minutes left.
- It ends after the whole session has passed: the session is in history, in today's focus and in the earned minutes, and the page shows it as done.
- A break started after such a late session starts now. On the old code this fails because no break is offered yet.
- Android is asked to stay awake once per Lock in, with the 90-second limit.
- Cancel starts nothing and lets the phone sleep again.
- Lock in works when the stay-awake request fails. On the old code this fails because no request is made.

New tests that also pass on the old code:
- The minute ends on time.
- Start now starts at once.
- The clock goes back during the minute.
- A session running elsewhere is left alone when the minute ends late.
- Windows is never asked to stay awake.

Totals: 724 passed, 0 failed, 1 skipped. The skipped one needs live test accounts.

### Checks

| Check | Command | Result |
|---|---|---|
| Code analysis | `flutter analyze` | No issues |
| Full test suite | `flutter test` | 724 passed, 1 skipped |
| New tests on the old code | `flutter test test/widget_test.dart`, only the new tests, on 161ea22 | 6 failed as they should, 5 passed |
| Android build and Kotlin tests | `Verify and build`, android job | Passed, both Android editions |
| Windows build, database and website | `Verify and build`, other jobs | Passed. Release and live-sync jobs were skipped. |

### Files changed

- [lib/app.dart](https://github.com/danarrigo/grindset/blob/53b557342221d29e8066344a774d5769bb8273b0/lib/app.dart): the calm minute asks the phone to stay awake and passes on when the session was due.
- [lib/app_controller.dart](https://github.com/danarrigo/grindset/blob/53b557342221d29e8066344a774d5769bb8273b0/lib/app_controller.dart): a session can start at a moment that has already passed.
- [lib/platform/native_tracker.dart](https://github.com/danarrigo/grindset/blob/53b557342221d29e8066344a774d5769bb8273b0/lib/platform/native_tracker.dart): the stay-awake request, on Android only.
- [TrackingRuntime.kt](https://github.com/danarrigo/grindset/blob/53b557342221d29e8066344a774d5769bb8273b0/android/app/src/main/kotlin/app/grindset/TrackingRuntime.kt): takes and releases the wake lock.
- [AndroidManifest.xml](https://github.com/danarrigo/grindset/blob/53b557342221d29e8066344a774d5769bb8273b0/android/app/src/main/AndroidManifest.xml): the wake lock permission.
- [test/widget_test.dart](https://github.com/danarrigo/grindset/blob/53b557342221d29e8066344a774d5769bb8273b0/test/widget_test.dart): the new tests.

### Check it yourself

1. Install this branch on an Android phone, unplugged, and sign in on the phone and the PC.
2. Choose 25 minutes, press **Lock in** and turn the screen off at once.
3. After about a minute and a half, look at the PC: the session should be running there.
4. Turn the phone on after 5 minutes: about 21 minutes should be left.
5. Press **Lock in**, then **Cancel**, and turn the screen off. Two minutes later no session should have started.

### Not verified & risks

- A really sleeping phone can't be tested here. The tests imitate one by moving the clock while the timer stands still.
- Some phone makers may ignore the stay-awake request. The session then still starts late and the PC locks late, but its times are right.
- In that case, after waking, the screen can show "Focus starts in 0:00" for the rest of the minute the phone slept through. Suggestion: also check the clock when the app comes back on screen.
- The app can't tell a sleeping phone from a clock set forward. If someone sets the clock hours ahead during the minute, the session is saved as finished.

### Decisions & assumptions

- "The press" is the moment the calm minute begins. The first time, Android's question about notifications comes before it, and answering that does not use up the minute.
- **Start now** does not release the lock early, so the new session can be saved and synced. It ends by itself within 90 seconds of the press.
- A failed stay-awake request is only written to the debug log, not shown.

### Links

- Branch: [fix/lock-in-on-time](https://github.com/danarrigo/grindset/tree/fix/lock-in-on-time) (no PR opened)
- Code commit: [53b5573](https://github.com/danarrigo/grindset/commit/53b557342221d29e8066344a774d5769bb8273b0)
- CI on that commit: [Verify and build, passed](https://github.com/danarrigo/grindset/actions/runs/52088117341). The two commits after it only add and remove this proof.

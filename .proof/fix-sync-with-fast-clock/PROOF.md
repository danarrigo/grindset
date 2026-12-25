## Proof

**Verification level:** 3 High risk - this changes the sync code that all devices share.

### Tasks

| Task | Result | What happens now |
|---|---|---|
| 1. Only the refused items wait | Done | Sessions, AI passes and study periods that start more than 5 minutes after the server's time stay on the device. Everything else syncs in the same round. |
| 2. Nothing lost, doubled or out of order | Done | The end of an earlier session goes up while the next one waits. Waiting items survive a restart and go up once. Items stuck before the update use the same waiting list, so they are released too. |
| 3. No server change, no changed times | Done | Only the app changed. With a right or slow clock, or without a server time, it behaves as before. |
| 4. Tell the person | Done | Settings and the Focus page say how fast the clock is. Both texts go away at the first sync after the clock is right. |
| 5. Test server refuses like the real one | Done | It refuses the whole request or batch, by its own clock, with the same codes. |
| 6. Tests | Done | 21 new tests cover every listed case. |
| 7. Docs and live test | Done | Three passages in the sync document were updated. Nothing in the live test changes: it uses the real clock, so nothing waits. |

### Tests

- With a clock one hour fast: a new session waits while a rule and usage go up and another device's rule arrives. 56 minutes later the session goes up, once.
- The clock is corrected in between; pause and resume; ending one session and starting the next; an app restart.
- A pass and a study period wait while older ones go up.
- Exactly 5 minutes ahead goes up; just over 5 minutes waits.
- A finished session from another device does not replace the waiting one. If another device is focusing when a waiting session goes up, the recorded focus time is kept.
- The texts appear and go away, on Windows and Android. A slow network does not trigger them.
- A right clock and a slow clock send the listed requests in the same order as the old code.

**On the old code:** 16 of the 20 new sync tests fail there, as they should. The other 4 pass because they describe what must not change: exactly 5 minutes, no server time, a right clock, a slow clock. To run them, the old code got a temporary way to set its clock. The 21st test covers only the new wording and was not run on the old code.

**Safeguards:** I removed four of the less obvious safeguards one at a time. Each time at least one new test failed.

**Totals:** 673 passed, 0 failed, 1 skipped (the live test). Before the change: 652 passed, 1 skipped.

### UI changes

Both sides show a clock one hour fast, just after starting a session.

| Screen | Before | After |
|---|---|---|
| Settings, 390x844 | ![before](https://github.com/danarrigo/grindset/blob/bd37d6798007356066e565d8f8683e414cf2355e/.proof/fix-sync-with-fast-clock/before-settings-390x844.png?raw=true) | ![after](https://github.com/danarrigo/grindset/blob/bd37d6798007356066e565d8f8683e414cf2355e/.proof/fix-sync-with-fast-clock/after-settings-390x844.png?raw=true) |
| Settings, 1280x900 | ![before](https://github.com/danarrigo/grindset/blob/bd37d6798007356066e565d8f8683e414cf2355e/.proof/fix-sync-with-fast-clock/before-settings-1280x900.png?raw=true) | ![after](https://github.com/danarrigo/grindset/blob/bd37d6798007356066e565d8f8683e414cf2355e/.proof/fix-sync-with-fast-clock/after-settings-1280x900.png?raw=true) |
| Focus, 390x844 | ![before](https://github.com/danarrigo/grindset/blob/bd37d6798007356066e565d8f8683e414cf2355e/.proof/fix-sync-with-fast-clock/before-focus-390x844.png?raw=true) | ![after](https://github.com/danarrigo/grindset/blob/bd37d6798007356066e565d8f8683e414cf2355e/.proof/fix-sync-with-fast-clock/after-focus-390x844.png?raw=true) |
| Focus, 1280x900 | ![before](https://github.com/danarrigo/grindset/blob/bd37d6798007356066e565d8f8683e414cf2355e/.proof/fix-sync-with-fast-clock/before-focus-1280x900.png?raw=true) | ![after](https://github.com/danarrigo/grindset/blob/bd37d6798007356066e565d8f8683e414cf2355e/.proof/fix-sync-with-fast-clock/after-focus-1280x900.png?raw=true) |

### Checks

| Check | Command | Result |
|---|---|---|
| Code analysis | `flutter analyze` | Passed, no issues |
| All app tests | `flutter test`, run in three parts | 673 passed, 1 skipped |
| New sync tests on the old code | `flutter test test/cloud_sync_test.dart` | 16 fail, 4 pass, as expected |
| `Verify and build` on GitHub | runs on push | Passed: checks, database, website, Android and Windows. The live sync and release jobs were skipped, as they don't run on this branch. |

### Files changed

- [lib/data/cloud_sync.dart](https://github.com/danarrigo/grindset/blob/7d7c95a01cee0cfd91f60e77c436dfe8e9272900/lib/data/cloud_sync.dart?raw=true): compares the clocks and decides what waits.
- [lib/data/shared_state.dart](https://github.com/danarrigo/grindset/blob/7d7c95a01cee0cfd91f60e77c436dfe8e9272900/lib/data/shared_state.dart?raw=true): keeps sessions in order while they wait.
- [lib/ui/cloud_panel.dart](https://github.com/danarrigo/grindset/blob/7d7c95a01cee0cfd91f60e77c436dfe8e9272900/lib/ui/cloud_panel.dart?raw=true): the text in Settings.
- [lib/app.dart](https://github.com/danarrigo/grindset/blob/7d7c95a01cee0cfd91f60e77c436dfe8e9272900/lib/app.dart?raw=true): the notice on the Focus page.
- [docs/shared-sync.md](https://github.com/danarrigo/grindset/blob/7d7c95a01cee0cfd91f60e77c436dfe8e9272900/docs/shared-sync.md?raw=true): the passages that became wrong.
- [test/cloud_sync_test.dart](https://github.com/danarrigo/grindset/blob/7d7c95a01cee0cfd91f60e77c436dfe8e9272900/test/cloud_sync_test.dart?raw=true) and [test/cloud_panel_test.dart](https://github.com/danarrigo/grindset/blob/7d7c95a01cee0cfd91f60e77c436dfe8e9272900/test/cloud_panel_test.dart?raw=true): the tests.

### Check it yourself

Use a test account and two devices.

1. On one device, turn off automatic time and set the clock one hour ahead.
2. Open Grindset and press **Sync now** in Settings. Under Account & cloud you see that the clock is about 1 hour fast, and no "Sync problem".
3. Open the Focus page. The notice is there, and a tap opens Settings.
4. Start a focus session, then change a rule. After a sync, the rule arrives on the other device and the session does not.
5. Turn automatic time back on and sync. Both texts are gone. The waiting session goes up about 55 minutes after it was started.

### Not verified & risks

- Not tried on a real phone or Windows PC, or against the hosted project. The tests use a stand-in server.
- A waiting session keeps its recorded time. When it goes up, other devices can show it as running until that recorded end, as they did before.
- If the clock is corrected after a session has already reached the server, that session still has a time in the future. Pausing and resuming it before that time passes can still bring back the paused one, as before.
- A clock 1 to 5 minutes fast can still lose a session started right after ending another one. The app did this before too. I left it, because the task starts at 5 minutes. It is worth its own task.
- Usage goes up at once, so another device can count time under a waiting pass or study period until that item arrives.

### Decisions & assumptions

- The server also refuses a new session while the last one, by its recorded end, has more than a minute left. So a session that follows another one can wait up to about 4 minutes longer. Otherwise it would be lost.
- The app remembers which session waited. If that session loses to another device after the clock is corrected, its focus time is kept.
- The clock is read before the request is sent, so network delay can never make it look fast.
- The Settings text is two sentences. It does not promise that waiting sessions sync as soon as the clock is right, because they don't.
- The sync code can now be given a clock, for tests only. Two existing test groups use it, and one existing test now uses a clock 4.5 minutes fast instead of 9, because 9 minutes now waits.

### Links

- Branch: [fix/sync-with-fast-clock](https://github.com/danarrigo/grindset/tree/fix/sync-with-fast-clock)
- Code commit: [7d7c95a](https://github.com/danarrigo/grindset/commit/7d7c95a01cee0cfd91f60e77c436dfe8e9272900)
- CI: [Verify and build, passed](https://github.com/danarrigo/grindset/actions/runs/51792196846)
- No pull request was opened, as asked.

## Proof

**Verification level:** 3 High risk - changes the shared sync core that every signed-in device depends on.

### Tasks
| Task | Result |
|---|---|
| Stop a new session being cut off when the previous one was ended just before (client-only, no server change) | Done |
| Never let a device take over a session it did not end itself | Done |
| If the server refuses the catch-up "end", fall back to today's behavior without a crash or stuck outbox | Done |
| Cover the same race for a quick pause then resume | Done |
| Tests reproducing the bug against a fake server with the real focus rules, plus a no-takeover test | Done |
| `flutter analyze` clean and full `flutter test` passing on Linux | Done |

### Tests
- Ending a break and starting a focus session 4 s later, before any sync: the focus session keeps running, the server holds it, no "Focus changed on another device" notice, nothing stuck in the outbox, and the break's history ends at the real end time - passing
- Pausing a focus session and resuming 2 s later, before any sync: the resumed part keeps running and the server holds it - passing
- A device whose clock runs ahead starts a new session while another device's break is still running on the server: it loses exactly as today (server keeps the break, local start is trimmed, notice shown) and it never sends an "end" for the other device's break - passing
- The server's shared session changed since this device last synced, so the catch-up "end" is refused: the new session loses as today, the outbox is empty, and the next sync runs cleanly with nothing re-sent - passing
- Reproduction check: with the fix taken out of the sync path, the first two tests fail (the new session is replaced by the old one, i.e. trimmed); with the fix they pass
- New tests added: the four above, in the existing cloud sync test file, using its fake server, which now optionally applies the server's focus rules (a different, unexpired session is refused; the same session with a later end is refused; a paused session only accepts its own resumed part)
- Totals: 412 passed, 0 failed, 1 skipped (the live Supabase test, which needs credentials)

### Checks
| Check | Command | Result |
|---|---|---|
| Lint | `flutter analyze` | pass (no issues) |
| Tests | `flutter test` | pass (412 passed, 1 skipped) |
| New tests repeated for timing flakiness | `flutter test test/cloud_sync_test.dart --plain-name 'a session started just after'` x5 | pass every time |
| CI | Verify and build workflow on the branch | see final hand-back message |

### Files changed
- `lib/data/shared_state.dart` - new check that builds a one-off "this session ended" change when the server still shows a session as running, this device's own history shows it ended it earlier (same id, phase and start, ended before the server's end and not in the future), and the waiting new session started after that end.
- `lib/data/cloud_sync.dart` - before uploading the waiting focus change, upload that one-off "end" first when there is one.
- `test/cloud_sync_test.dart` - fake server can apply the real focus rules; four new tests.

### Check it yourself
1. On one signed-in device, start a break, let it sync, then end it and start a focus session within a few seconds.
2. After the next sync the focus session should keep counting down, no "Focus changed on another device" notice should appear, and other devices should show the focus session.
3. Optionally, in Supabase, the account's `shared_state` row for `focus/active` should hold the focus session's id, and `shared_receipts` should show the break's end followed by the focus start.

### Not verified & risks
- Not run against the hosted Supabase project; the server rules were mirrored in the fake server from the latest migration.
- If the catch-up "end" is accepted by the server but its reply is lost (network drop), the next sync falls back to today's behavior for that one start (it gets trimmed). It cannot do worse than today.
- Between the two uploads another device could briefly see the old session as ended rather than replaced; this is a few milliseconds and reflects what really happened.
- During a quick pause and resume, the catch-up "end" does not carry the paused time left; the resumed part replaces it immediately, so no device should act on it.

### Decisions & assumptions
- The catch-up "end" is only sent when the waiting change is based on exactly the server revision this device last confirmed; otherwise it is skipped and the server decides as today. This keeps any device from overwriting state it has not seen.
- The new session must have started at or after the recorded end, as an extra guard against using an unrelated history row.
- A fresh change id is used for the catch-up "end", as the brief asked; it is not stored in the outbox, so a failed attempt leaves nothing behind.
- To run the tests in this sandbox, the Linux GTK/X11/Xi development packages had to be installed (system packages only, no project dependency changed).
- Confirmed the existing behavior the fix relies on: an accepted change rebases the waiting change's base revision, and a received value is not applied over a waiting outbox row.

### Links
- Branch: `fix/focus-sync-early-end`
- Commit: `48c7cab` (the fix)
- CI: see final hand-back message

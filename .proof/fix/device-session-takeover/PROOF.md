## ✅ Proof

**Verification level:** 3 High risk - changes the auth/permission trigger that decides which sign-in owns a device row.

### Tasks
| Task | Result |
|---|---|
| New migration `202612180002_device_takeover.sql` that replaces `guard_device()` so a newer sign-in takes over its device from an older live session | ✅ Done |
| Takeover only when the caller's session is active, was created after the owner's session, and owns no other device; otherwise still "Another active session owns this device" (42501) | ✅ Done |
| Keep every other branch, the function style (plpgsql, empty search_path, not security definer) and the EXECUTE revoke | ✅ Done |
| SQL tests for takeover, old session locked out, session owning another device denied, older session denied | ✅ Done (new `test/sql/device_takeover.sql` + CI step) |
| Existing revoked-device and hijack tests unchanged and passing | ✅ Done |
| Run the SQL suite locally like CI, push, and confirm `Verify and build` passes | ✅ Done |

### Tests
- A phone whose old session is still live (offline sign-out) is taken over by a newer sign-in on it, and then uploads usage — ✅ passing
- After the takeover, the older session can no longer upsert or update the phone's row (42501), and the row keeps the new owner — ✅ passing
- A newer session that already owns a tablet cannot take over the phone (42501) — ✅ passing
- A session created before the phone's owner cannot take it over, by upsert or plain update (42501) — ✅ passing
- Denied attempts change nothing: the phone's label and the tablet's owner stay as they were — ✅ passing
- All existing SQL tests (shared state, delete account, focus hours, strict mode, AI passes, study periods, earned time, revoke device incl. hijack checks) — ✅ passing, files unchanged
- The new test fails on `main` without the migration, with exactly the reported "Another active session owns this device" error, so it reproduces the bug
- New tests added: `test/sql/device_takeover.sql` (the five checks above)
- Totals: 9 SQL test files passed, 0 failed, 0 skipped (locally and in CI)

### Checks
| Check | Command | Result |
|---|---|---|
| SQL suite, local Postgres 16 (bootstrap, all 17 migrations in order, each test file) | same psql steps as the `database` job | ✅ 9/9 passed |
| Same suite without the new migration (bug reproduction) | same, new migration left out | ✅ new test fails as expected, others pass |
| `guard_device()` privileges after migration | catalog query | ✅ not security definer, `search_path=""`, no EXECUTE for `anon` or `authenticated` |
| CI `Verify and build` on the branch | GitHub Actions | ✅ success (database, checks, website, android, windows, release-plan) |

### Files changed
- `supabase/migrations/202612180002_device_takeover.sql` — new migration that replaces `guard_device()` with the takeover rule
- `test/sql/device_takeover.sql` — new SQL tests for takeover and its denials
- `.github/workflows/verify.yml` — runs the new test file in the `database` job, after `revoke_device.sql`

### Check it yourself
1. On a fresh Postgres 16: run `test/sql/bootstrap.sql`, every file in `supabase/migrations/` in name order, then `test/sql/device_takeover.sql` with `psql -v ON_ERROR_STOP=1`.
2. You should see "Device takeover checks passed." Leave out `202612180002_device_takeover.sql` and the same test stops with "Another active session owns this device".
3. After applying to the hosted project: sign out of a device while offline, sign in again on it, and sync should resume instead of failing.

### Not verified & risks
- Not applied to the hosted Supabase project (out of scope). Apply it before relying on the fix; existing clients need no update.
- Not tested end to end with a real app and gotrue: the test simulates the stale session by inserting it into the test `auth.sessions` table.
- Trade-off of the rule: any newer live session of the same account that owns no device yet can take over a device row whose owner is older, if it knows that device's id. The cost is limited to the same account: the older device's next upsert fails with 42501 until it signs in again, which takes the row back. Another account still cannot touch the row (RLS by `user_id`).
- The older session is not ended by the takeover; it still counts as active for the account. Before and after this change, `active_device()` checks only that the row is not revoked, not which session owns it. This is unchanged behavior, noted here for awareness.
- Two newer sessions racing for the same row are serialized by the row lock; whichever writes last must still be newer than the session it replaces.

### Decisions & assumptions
- "Created after" is strict: a session with the same `created_at` as the owner's cannot take over.
- The "already owns another device" check covers revoked and live rows alike. A session that owns a revoked row already fails `session_active()`, so this matches the brief.
- Added a new test file and CI step instead of growing `revoke_device.sql`, so the existing revoke and hijack tests stay byte-for-byte unchanged. It uses its own test user, so it doesn't depend on the other files.
- No docs changed: `docs/shared-sync.md` and `docs/supabase-deployment.md` don't describe device ownership. When the migration is applied, a deployment-history entry could be added.

### Links
- Branch: `fix/device-session-takeover`
- Commit: `40259f4ae5502cdbd38c219c3822c1a63fee1b2c`
- CI: ✅ success — https://github.com/danarrigo/grindset/actions/runs/50284597853

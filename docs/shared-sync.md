# Shared account state

For a new project, apply every migration in `supabase/migrations/` in filename order. The owner's project is already deployed, so read the [deployment history](supabase-deployment.md) before you replay any DDL. Usage stays a journal of confirmed intervals that devices can only add or extend. The server deletes those that ended more than 30 days ago every night, and each device keeps its own copy. Shared rules, the account timezone, the active focus session and timer history use a separate protocol with revisions. Public clients never get an admin key.

## Offline and conflict behavior

A local change and its SQLite outbox snapshot commit together. The outbox merges edits to the same entity and keeps one mutation ID across retries. An acknowledgement for an older upload cannot clear an edit made after it. Each change asks for a sync right away. A session, AI pass or study period that starts more than 5 minutes after the server's time waits on the device until the server accepts it, and everything else syncs meanwhile. Signed-in apps also poll every 30 seconds and back off after failures.

- Named activity rules and their source links, budgets and schedules are shared.
- Focus block toggles stay on each device. A newly downloaded activity blocks during focus on that device too, until you turn that off there or use a focus profile.
- Whether an activity needs earned time is shared, as `earned_block`. Focus toggles from a profile or another device do not change it. Changing when the activity blocks, in its editor, does. Versions before 1.8.0 did not send it, so a device keeps its own answer until an edit sends one.
- When each app or site started to need earned time is shared, as `counted_from`, so every device counts the same minutes. What stops needing earned time and needs it again the same account day keeps its earlier moment, which each device remembers locally. Entries older than two days are dropped at the next edit. Versions before 1.18.0 ignore it and drop it when they save the rule, and then the whole day counts.
- The first confirmed timezone becomes the account's timezone, and other devices adopt it. If two devices change the timezone, the user reviews the conflict as with rule edits.
- One confirmed active focus slot is the source of truth. A second session cannot replace it while it is paused or has more than a minute left, even if a client knows its revision. A session that is over never blocks a later one, even from a device that is behind. In its last minute, a device whose clock says it is over may replace it, so a slightly fast clock loses nothing. When other offline starts or ends conflict, the device adopts the confirmed slot and explains why. Focus time already spent locally is kept and counted as part of the union. A start that lost and has no elapsed time does not turn into an interval, unless it waited because the device's clock was fast: its recorded time is kept.
- Each history session keeps a fixed identity, and its known end can only move earlier. A confirmed early finish also closes the matching active slot in the same step. Replayed acknowledgements cannot bring finished timers back.
- An outdated rule or timezone edit never overwrites confirmed policy without asking. Its full payload stays in `sync_conflicts`, and Settings shows both versions for review. **Use saved edit** replaces the version shown in the dialog. If someone else edited it in the meantime, it can conflict again. **Keep confirmed** discards only the saved edit.
- An offline device keeps the last confirmed remote state, so a shared budget can go over before the device reconnects. Grindset never extends confirmed usage across a disconnection.

## AI passes

Earned time leaves out time under an AI pass on every device of the account. Each pass is recorded in its own table, `ai_passes`, with its device, app or site, start and end. A pass for a Windows program also covers the other Windows programs of its catalog service, which each device works out from that one record. Passes never change, so they need no revisions, and app versions without the table keep syncing. A pass opens its app only on the device that granted it, so only that device's usage is left out. Passes upload before usage, unless they wait for the server's clock, and download after it. A device without an account keeps its passes locally. Passes granted by versions without this table still count against that day's earned time. A device on such a version also counts pass time from other devices until it updates.

Apply the migration before you release a version that has this feature. Without the table, that version's usage sync fails.

## Server invariants

`apply_shared_changes` takes the owner from `auth.uid()` and requires a registered device of that owner. Signed-in clients can read their own shared records but cannot write to tables directly. The RPC checks source identifiers and session and rule payloads. It rejects page paths, URLs and metadata as usage sources.

Each account has its own revision counter, and revisions are handed out one at a time. Each revision is assigned while the account row is locked, and they commit in that order. So reading changes after a known revision cannot skip a lower revision that has not committed yet. No lock spans accounts. Tombstones keep entity versions. Mutation receipts never change, so a lost acknowledgement can be replayed safely, even after another device edits the same item.

SQLite schema 2 adds confirmed versions, a durable outbox and saved conflicts. Timers, intervals and settings from schema 1 migrate without losing history. Local history stays tied to its first cloud owner, and another account cannot upload it.

## Verification and limits

Dart tests run real controller and SQLite code, and the real Supabase client against a loopback HTTP contract fixture. They include two separate device databases, finishing a shared timer, blocklists on each device, paginated changes, conflicts, and races where a newer edit meets an older acknowledgement.

`test/sql/ai_passes.sql` tests RLS for two users on pass records, add-only access, rejected values and account deletion. `test/sql/bootstrap.sql` and `test/sql/shared_state.sql` apply the real migrations to PostgreSQL 16. They test idempotency, compare-and-set, rejected payloads, shortening history, denied direct writes and RLS for two users. In that local SQL suite, Auth is a fixture, not real Supabase Auth.

The owner's deployed project passed these checks with separate clients and journals stored in files: real Auth confirmation and password login, RLS while signed in, shared state and usage, recovering from conflicts after the network dropped, and local-only reset. Downloads of revisions ask for ascending order explicitly. The hosted test caught the SDK's descending default, and the pagination fixture now checks sort order. A later run of the installed apps on Windows and the Android emulator confirmed email confirmation from the inbox, native password login, and shared timezone, sessions, history, rules and budgets. It also confirmed focus flags that stay on each device, and Android downloading confirmed Windows usage. The default localhost confirmation redirect is still an onboarding bug. Reliability on physical devices and offline conflicts in installed apps are still unverified. See [deployment evidence and limits](supabase-deployment.md). Native background scheduling and distribution policies are separate from the database contract. Sync is not instant push from the server. Receipts and focus history still need a retention policy, and Grindset deletes no other records on its own. Settings has a private export and a reset that only touches this device. It signs out and restarts before another account can use the device. Reset waits for uploads in progress, so it cannot undo a request the server already accepted. See [device data controls](data-controls.md).

For isolated Windows testing, pass `--data-dir=<owned test directory>` to the executable. This picks a separate local journal, not another cloud account. Do not point it at a journal another process has open.

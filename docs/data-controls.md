# Device data and account switching

## Export

Settings > **Export data** creates a private JSON archive. Windows uses a save dialog. Android uses the system document picker and needs no broad storage permission. Cancelling the picker changes no app data.

Grindset first takes a consistent SQLite snapshot, then writes it out on a background thread in batches of at most 500 rows. The archive holds settings from a fixed allowlist, all confirmed and pending intervals, AI pass times, timer history, the confirmed shared state, offline edits not yet uploaded, and saved conflicts. The live database is not kept open while the user picks where to save. Grindset deletes its private temporary snapshot and output folders afterwards.

Suggested filenames follow `grindset-export-*.json`. Format `grindset-export`, version `1`, which older versions named `lockin-export`, records the export time in UTC and the SQLite schema version. Table rows keep their stored fields, and interval timestamps are UTC epoch milliseconds. Table fields and settings that hold JSON stay as JSON strings. The archive leaves out auth credentials, browser pairing tokens and settings this version does not know. Device and account identifiers and activity timestamps are personal data. The archive is not anonymous, so store it securely. Grindset cannot import an archive.

## Sign-out and another account

Signing out keeps the history and the account it belongs to. Another account cannot upload or take over that journal. If a different account signs in, the login screen signs it out again and tells the user to export or reset first. The sync protocol also refuses a different owner before any upload, on its own.

To change accounts, export anything you want to keep and choose **Reset this device**. Confirm **Reset and close**, reopen Grindset and sign in to the other account. This is a restart on purpose. Grindset does not swap SQLite or auth ownership while running.

## Reset

A runtime backed by a file holds an OS lock on its journal until SQLite closes. A second Windows instance using the same folder cannot keep writing after a reset. It gets a startup error, which the user can close, pointing to the app already in the tray. If the process dies, the OS releases the lock. Grindset does not treat a leftover lock file as a live owner.

[Strict mode](strict-mode.md) refuses a reset while it is locked.

Reset affects only this device:

1. Stop polling and tracking, and wait for the current observation. Cancel scheduled completion alerts, replace browser credentials, and finish and close browser requests.
2. Stop automatic sync and wait for open requests. An upload already sent may have reached the account. Reset does not delete anything in the cloud.
3. Sign out locally. When offline, Grindset tries the remote logout but may not reach it. Other devices stay signed in. Saving auth state happens in order and is then sealed, so a late token refresh cannot bring the session back after reset.
4. In one transaction, delete local settings, history, the account binding, revisions, pending edits and conflicts. Then checkpoint and truncate the WAL and compact the journal.
5. Turn off start at Windows sign-in for the normal installation and close the app. A preview run with `--data-dir` keeps the installation's startup entry instead. The next launch creates a new device ID with tracking and alerts off.

Reset does not delete cloud records, exports saved elsewhere, backups, or the usage history and permissions the OS keeps. Android cannot fill in the previous account's system usage for new collection windows. Deleting SQLite rows does not guarantee the data is unrecoverable from an SSD or an external backup.

If reset fails, Grindset shows only a recovery screen with a close button, never a half-reset account screen. Some steps may already be done. Close and reopen the app before you retry. Grindset never tries to delete anything in the cloud.

## Windows interruptions

Each successful Windows tracking poll stores a local heartbeat. That includes polls that correctly see a locked or idle screen and count no activity. A gap longer than five seconds between successful checks records the latest interruption. The record survives restarts and later successful polls until you dismiss it in Settings. Stopping tracking on purpose clears the heartbeat, so it does not show up as a crash. Older builds had no heartbeat, so earlier interruptions cannot be rebuilt.

The notice reports a gap in confirmed tracking checks. It does not claim you were active for the whole gap. Grindset never estimates or uploads missing usage. When a notice needs review, the Focus screen shows only a small pointer to Settings.

## Verification

Targeted tests use real SQLite snapshots, closing and reopening, the public controller and Settings actions, and the real Supabase client against the existing loopback contract fixture. They cover leaving out secrets, pending edits, confirming and cancelling reset, sealed late auth writes, finishing uploads in progress, the new device ID, and interruption notices that stay until dismissed and invent no activity. The OS file picker and live Supabase behavior are checked separately on devices and in deployment. These tests do not prove those paths.

On 2026-11-13, native Windows checks used the isolated local-mode bundle `b31a5dc`, which has the same export and reset code as `5f3ac3c`. The tester opened the real save dialog and cancelled it, then saved an archive to Documents through the same dialog. Its device ID matched the test journal, both timer history rows were there, and auth and pairing settings and token values were not. Cancelling the native reset kept the device ID and history. Confirming reset closed the process and emptied all six local tables. Reopening created a different device ID with no history and tracking and alerts off. The archive saved in Documents was still intact. The first check for process exit waited only ten seconds, which was too short. The closed process and empty tables were confirmed after that, so this does not show that reset is instant.

A later native tracking run of `4791d85` showed a Settings notice for the gap from `08:31:00` to `08:31:12 UTC` on 2026-11-13, and the notice stayed. After Defender killed the process, the notice was still in its SQLite journal. No interval covered the time inside the gap, `08:31:01` to `08:31:11 UTC`. This shows the native notice appears and is stored without estimating the gap. It does not cover restarting or dismissing it natively. Defender quarantined the executable before those checks could run. See [the Defender blocker](packaging.md#defender-acceptance-blocker-2026-11-13).

On the dedicated API 36.1 AVD, the installed `14b597f` opened the real Android document picker and saved a `lockin-export` version 1 JSON archive to Downloads. The archive held both shared session records and 49 confirmed intervals, and no auth or browser pairing credentials. The native reset dialog was cancelled, opened again and confirmed. Android went back to the launcher, and a separate snapshot found no rows in all six local tables. The private export was still there. This covers the Android picker, export and local reset. It does not cover downloading data again after reset, or behavior on a physical phone.

A separate test with the hosted client confirmed local sign-out, that cloud data stayed, and that another client could still refresh its token after reset. It does not cover a signed-in native reset on Windows, downloading data again on native Android after reset, or physical phones. Those are still separate acceptance checks.

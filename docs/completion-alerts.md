# Completion alerts

Alerts are on by default, and Settings turns them off. They work whether or not tracking is on. On Android, the first **Lock in** asks once for the permissions they need. Grindset keeps one OS schedule, ID 4302, and replaces or cancels it when a timer changes or alerts are turned off. You still start the next phase yourself, in the app or with a button on the alert. Grindset rounds UTC deadlines up to the next whole second, because the notification SDK stores whole seconds. An alert must never announce the end before the real deadline.

Android uses the platform notification and alarm APIs. Exact alarms need a separate permission. If that permission is denied, Grindset schedules an inexact alarm, and the app warns that the alert can arrive late. Windows uses scheduled toasts. Turned-off OS notifications, battery management from the phone maker, force-stop and other OS policies can stop an alert from arriving. A Windows install without a package can cancel a pending schedule. Removing a toast that already arrived needs a package identity.

## Verified evidence

- Dart, controller and real SDK tests cover opting in, UTC scheduling, early cancellation, denied permission, the inexact fallback, changes to shared sessions, restoring saved state, retrying initialization, clock skew and races while scheduling is in progress. Only the OS method channel is mocked.
- Both native builds and the full suite of 68 Flutter tests pass with the notification code. GitHub Actions runs the native build checks.
- On the dedicated API 36.1 emulator, the real **Lock in** button started a one-minute session at `2026-11-12T01:17:11.415729Z`, ending at `01:18:11.415729Z`. Android AlarmManager recorded an exact RTC wakeup for `01:18:12.000Z`. Before the deadline, the UI was closed and the background process was killed, and `pidof` returned nothing. NotificationManager then recorded notification 4302 on channel `lockin_completion` with the title **Focus complete**, posted at `01:18:12.775Z`. A capture of the real notification shade confirmed it. Activity tracking was off. The notification and exact alarm permissions were granted as fixed emulator state, so this does not cover every permission dialog or every phone maker's behavior.
- Windows accepted the real app's alert into its toast schedule with tag 4302 and the correct generic title and body. A native regression check on commit `3986b5e` also scheduled a session whose start was two minutes ahead of the receiving device's clock. It started at `01:26:31.724934Z` and ended at `01:27:31.724934Z`, and the OS scheduled it for `01:27:32Z`. Nobody has yet seen the toast appear on Windows.

## Clock skew regression

During native testing, the emulator clock ran behind the host. The first version required the receiving device to see the session as already running. So a shared session starting slightly in the future skipped its end alert without any error. Scheduling now checks whether the confirmed **end** is still in the future. This fixed the native reproduction, and a regression test covers it. It does not change how usage is counted or guess activity while a device is disconnected.

## Windows cancellation acceptance, 2026-11-13

The real Windows build of `4791d85`, from the successful CI run `43363379837`, ran with a fresh isolated `--data-dir`, tracking off and no signed-in account. In the real UI, completion alerts were turned on and the duration set to one minute:

- **Lock in** created OS toast schedule tag `4302` with the title **Focus complete** and deadline `2026-11-13T04:58:13Z`. Confirming **End session** before the deadline removed it from `ToastNotifier.GetScheduledToastNotifications()`.
- A later one-minute session created tag `4302` for `05:10:27Z`. Turning off **Completion notifications** in Settings while the timer ran removed that pending schedule too.

These checks used native scheduling and cancellation, not mocked method channels. A later schedule expired, but nobody captured a visible toast, so delivery on screen is still unverified. No OS notification settings were weakened to claim delivery.

A later native run of `14b597f` turned on completion alerts and started a one-minute focus session in the real Windows UI, from `2026-11-13T11:16:53.853681Z` to `11:17:53.853681Z`. A time-limited observer on the Windows shell UI did not capture a completion toast. Nobody ruled out gaps in what the observer could see, or the OS hiding the toast. So this run neither passes delivery nor proves a plugin failure. Cleanup found no pending alerts with tag 4302, stopped the test preview and turned off its local alert and tracking settings. OS notification settings did not change.

### Installed app, hidden window

The `3a312e4` Windows installer was installed for the current user into a separate `Lockin-Acceptance` directory, after a check that it would not replace an existing Lockin installation. In the real UI, alerts were turned on and a one-minute session started at `2026-11-13T14:57:38.659249Z`, ending at `14:58:38.659249Z`. Windows reported pending tag `4302` for `14:58:39Z`. The app was then closed to the tray. Win32 reported the app's window as hidden while its process still responded.

The observer for visible toasts started only at `14:59:10.7767216Z`, after the deadline, and saw no toast. The owner was not sure whether they saw it. This attempt is therefore **unverified**. It is neither a delivery pass nor evidence of failure. A repeat needs the observer running before the deadline. Afterwards the test app was closed, its local tracking and alert settings turned off, no pending test alerts remained, and only the temporary installation was removed. Normal browser profiles and OS notification settings did not change.

## Still required

Still to check: delivery on a physical Android phone, revoking notification and exact alarm permissions, how inexact alarms arrive, battery restrictions from phone makers, and whether toasts appear on Windows. Timer changes that come from the cloud need a live Supabase check, which HTTP and controller tests cannot replace. Never call an alert delivered only because a scheduling API returned success.

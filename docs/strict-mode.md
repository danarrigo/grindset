# Strict mode

Strict mode is a switch in Settings that all of an account's devices share. It is stored as the shared setting `strict_mode` with the value `{"enabled": bool}`.

It is **locked** while any of these is true, as computed by `AppController.strictLock`:

- a focus session is running,
- Focus hours are on,
- a rule's daily limit is reached, or a rule's set times are on.

While it is locked, `AppController` refuses these with `StrictModeLocked`:

- ending a focus session early,
- deleting a rule or saving it less strict. `isStricter` defines stricter as no app removed, no limit raised or removed, and "While I'm focusing" and every set time kept,
- shortening or turning off Focus hours, switching focus profiles, changing the timezone,
- stopping tracking, resetting the device, turning strict mode off.

Making things stricter always works.

## Keeping Grindset running

- **Android**: Grindset ignores the notification's Stop button. It blocks Android's uninstall screen like a restricted app through `setStrictLock`. The packages are `com.android.packageinstaller` and `com.google.android.packageinstaller`. Grindset does not stop anyone from removing permissions in Settings.
- **Windows**: Quit is disabled in the tray. A per-user scheduled task named `Grindset strict mode` starts `grindset.exe --background` every minute. A single-instance mutex in `windows/runner/main.cpp` makes extra copies exit. Grindset removes the task when the lock ends and on uninstall. Each launch sets Quit and the task from the current lock. So Grindset reopened during a lock keeps Quit disabled, and a launch with no lock removes a leftover task.
- **Browsers**: while websites are blocked, Grindset blocks a browser in front as a whole app only when neither its extension reports nor its address bar can be read. See `docs/windows-address-bar.md`.

Grindset does not stop anyone from uninstalling it on Windows.

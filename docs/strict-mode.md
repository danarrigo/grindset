# Strict mode

Strict mode is a switch in Settings that all of an account's devices share. It is stored as the shared setting `strict_mode` with the value `{"enabled": bool}`. Settings sums it up as: once a block starts, you can't end it early or loosen rules until it ends.

Turning it on asks for confirmation first. The dialog says what strict mode refuses, and whether it locks right away because a block is already on or no earned time is left.

Strict mode only refuses changes inside Grindset. It does not stop anyone from quitting Grindset, stopping tracking from Android's notification or uninstalling it.

## When it is locked

It is **locked** while any of these is true, as computed by `AppController.strictLock` from `blockingNow`:

- a focus session is running or paused. A paused session still counts as focusing. It ends by itself once it has been paused for 15 minutes (`AppController.pauseLimit`), with or without strict mode,
- Lock hours are on, even when no rule blocks while focusing,
- a rule's daily limit is reached, or a rule's set times are on.

## What it refuses

While it is locked, `AppController` refuses these with `StrictModeLocked`:

- ending a focus session early, running or paused. Pausing still works,
- deleting a rule or saving it less strict. `isStricter` defines stricter as no app removed, no limit raised or removed, and "While I'm focusing", earned-time gating and every set time kept,
- shortening or turning off Lock hours, switching focus profiles, changing the timezone,
- turning off earned time or earning faster, shortening the unlock pause, marking past use as study,
- applying a saved offline edit from a sync conflict,
- stopping tracking from the app, disconnecting the browser extension, resetting the device, deleting the account in the app,
- turning strict mode off.

## With no earned time left

Running out of earned time does not lock everything. While strict mode is on, earned time is on, a rule gates earned time and no earned minutes are left, `AppController.earnedLock` refuses only these:

- turning off earned time or earning faster,
- deleting a rule that gates earned time or saving it less strict,
- changing the timezone, which moves the start of the day and could count earlier focus again,
- marking past use as study, and applying a saved offline edit from a sync conflict,
- stopping tracking from the app, disconnecting the browser extension, resetting the device, deleting the account in the app,
- turning strict mode off.

Stricter changes still work, and rules that only track can still be loosened or deleted. So does switching focus profiles, which never changes what needs earned time. Focusing until a minute is earned lifts it.

## What still works

Making things stricter always works, and so does adding a rule. A break is never offered in strict mode, and a break that started before strict mode was turned on stops lifting rules once it is on. The unlock pause does not apply, because strict mode refuses instead. An AI pass still works: an allowed AI check opens its one app or site, or all Windows programs of one service, even while locked. The exception is a browser blocked by strict mode's own browser rule below, which cannot ask for a pass. Starting the study switch still works.

## Where it is enforced

Each app checks the lock on its own device, from the state it has synced. The server only checks that the setting has the right shape, as `validate_shared_value` does for `strict_mode`. So a device that is offline, or has not yet synced the session or usage that locks the others, can loosen rules or turn strict mode off, and that change then syncs to every device. The website's delete-account page calls `delete_account` directly and is not covered by strict mode.

## Platforms

- **Windows**: Quit in the tray always works. Versions up to 1.9.0 disabled Quit during a lock and used a per-user scheduled task named `Grindset strict mode` to reopen Grindset every minute. The installed app now deletes that task each time it starts. Runs with `--data-dir` leave it alone. The installer still pauses the task during an update and deletes it on uninstall.
- **Android**: since v1.6.36, the notification's **Stop tracking** button always works, and strict mode does not cover uninstall screens. Grindset does not stop anyone from removing permissions in Settings.
- **Browsers on Windows**: while strict mode is locked, or no earned time is left, and websites are blocked, Grindset blocks a browser in front as a whole app only when neither its extension reports nor its address bar can be read, after about 10 seconds of grace. A browser the extension does not support is blocked with a message to use Chrome, Edge, Firefox or Zen. See [websites on Windows without the extension](windows-address-bar.md).

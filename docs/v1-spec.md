# Grindset v1

This is the scope approved for the first version, in November 2026, kept as a record. Later versions changed parts of it: an AI can open a blocked app for a few minutes, the Focus screen follows the light or dark appearance, and it shows more than the timer. The README describes the current app.

Approved scope: a personal focus product for Windows and Android that may become commercial later. It uses Flutter and Dart, Kotlin for Android integrations, Win32 through Dart FFI, local SQLite through Drift, Supabase Auth and Postgres under the owner's account, and a Chrome and Edge extension on Windows.

## Behavior

- Pomodoro with 25 and 5 minute defaults, and custom durations. The user starts each phase. One focus session is shared across devices, and each device has its own focus blocklist.
- Track the foreground app all day, whether or not the UI is open. On Windows, track the active tab. On Android, track browser totals only. Do not count background processes as foreground usage.
- Start at Windows sign-in and run from the tray. On Android, use the native background mechanisms Android allows. Revoked permissions, force-stop, uninstalling, shutdown and OS restrictions can stop the app. Show these failures instead of claiming enforcement never stops.
- Locking the device stops counting. Idle detection must not mistake video playing in the foreground for the user being away.
- Session blocks, shared daily activity budgets and repeating scheduled blocks. Any active restriction wins. A break turns off only the session restriction.
- Named activities link source identifiers, such as a domain on Windows and a package on Android. A shared budget measures the UNION of that activity's intervals across devices, not their sum. Keep reports for each device separate. Count a shared focus session once.
- There is no override. A block lasts until its focus session, schedule window or budget day ends. The block screen only leaves the app. The override was removed in 2026-11 to make blocking strict.
- Work offline with local history and rules, and with the last confirmed activity from other devices. Mark devices that have not reported recently, and uploads still pending. Never extend an offline device's open interval past its last confirmed observation. Reconcile on reconnection. A shared budget can go over while a device is disconnected.
- One account timezone sets schedule and day boundaries, and timestamps are UTC. Start with the first device's timezone and let the user change it.
- Sync activity identifiers and intervals with timestamps. Do not collect page titles, full URLs, screenshots or keystrokes. Windows executable paths stay on the device.
- Isolate each user's database from the start. No service-role or admin secrets in clients. No billing or public release in this milestone. Acceptance in the Android store needs a separate policy review.

## Interface direction

- Approved direction: **D, Minimal**, from the [isolated design comparison](https://github.com/danarrigo/grindset/tree/design/apple-focus-prototype/lib/ui/focus_prototype). Use the licensed Inter font and Flutter Cupertino Icons, not proprietary Apple fonts.
- The Focus screen shows only the time, one **Lock in** or end button and a small menu. It also shows a small build status and real error or completion messages. It has no dashboard figures, presets, cards or prototype controls. After the request for a desktop workspace, wide desktop windows got a fixed navigation outside this screen. Phones keep navigation in the Focus menu.
- Start at once with the selected duration and current focus rules. Do not show a setup form on every start. Duration and the focus or break choice live in the menu and cannot change a running session. Save duration choices at once, and remember focus and break durations separately. This also applies when no session starts or a session ends early. The user still starts each phase, and ending early still asks for confirmation.
- Keep the minimal timer layout on phone and desktop. Focus stays dark whatever the system appearance is. On Windows, Grindset opens as a real 1120×720 desktop workspace with a minimum of 840×560. It has fixed navigation, keyboard shortcuts and Rules and Settings screens with several columns, not a window the size of a phone. Secondary screens follow the system light or dark appearance.
- Keep Activity, Rules, Devices and Settings reachable from the Focus menu. Focused time today belongs in Activity, and budgets for each activity belong in Rules. Do not make up one remaining allowance by adding unrelated limits together.
- Show the selected duration while idle, the countdown to the deadline while running, and zero with a completion message when done. Never show zero before the deadline. No slogans, decorative progress rings or fake live status.
- Show tracking failures and unfinished enforcement plainly. Use a short status for the timer only and accessible build details, not a live badge that misleads.
- Keep text contrast readable, tap targets large enough on phones, and forms usable while the keyboard is open.

## Verification

Test the timer and rule flows the user sees, budget accounting by interval union, timezone and day boundaries, saving and restarting, and the native interfaces for permissions, tracking and blocking. Check native background behavior on Windows and on a physical Android phone. Do not infer it from unit tests or a dashboard demo.

## Delivery

Build and verify one end-to-end slice at a time. Show integrations that are not available as unavailable. Never seed made-up activity, show disconnected devices as live, or advertise background enforcement before it is wired up and tested on devices.

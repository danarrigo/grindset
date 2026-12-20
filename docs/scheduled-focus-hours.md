# Lock hours

**Rules > Lock hours** sets times when every rule with **While I'm focusing** blocks, as if a focus session were running, without a timer. The account has one schedule, synced to all signed-in devices as the shared setting `focus_hours`. Its value is `{"schedules": [...]}`, checked like a rule's schedules, with at most 64 windows. An empty list means off. Each device still chooses which rules block while focusing, as it does for focus sessions.

The block reason is **Lock hours**. While no session runs, the Focus page shows "Lock hours until <time>". Times use the account timezone. An overnight window belongs to the weekday it starts on. A window includes its start time and excludes its end time.

While Lock hours are on, [strict mode](strict-mode.md) is locked, even when no rule blocks while focusing. While locked, Lock hours can grow or widen, but not shrink or turn off.

Before v1.6.9, "Schedule focus hours" created an ordinary rule named Focus hours with its own apps and schedule. Those rules still work as before, and you can edit or delete them like any rule.

As with any rule, tracking and the matching blocking integration must be on.

## v1.4.0 acceptance

Build `4c4af45` passed all five build and verification jobs in CI run `43647034313`. All 124 Flutter tests passed, with one live test skipped because it needs credentials. Analysis and the extension and site tests passed too. The tests cover keeping several windows, removing them, invalid weekdays, overnight boundaries, named timezones, schedule enforcement without a timer, executable names with spaces, explicit discovery, cancelled and failed browsing, and keeping existing rules. The desktop and mobile Rules goldens were reviewed and updated.

A real portable Windows preview ran with an isolated `--local-only --no-alerts` journal and an empty Windows Forms app made for the test. **Find apps on this PC** found the app as running. Filtering and ticking its checkbox saved its real identifier, `windows:grindset-blocking-fixture.exe`. Nobody typed an identifier by hand. The real editor saved two time windows, Saturday and the account timezone America/Los_Angeles. A separate read-only SQLite query on Windows confirmed the selected source, both windows, no daily budget, manual focus off and no active session. After the real tracking disclosure was accepted, switching back to the test app minimized it and showed a 1920×1200 restriction screen labeled **Scheduled restriction**. The test changed no clocks and used no made-up sessions or cloud records.

Only the test app's window was captured. Afterwards the preview and the test app were closed, and local test tracking and alerts were turned off. The check confirmed that no cloud owner was linked and that the normal startup entry had not changed. The evidence is in the temporary directory `grindset-v1.4-acceptance`. The browse round trip through the native file dialog was not repeated. Widget tests cover selecting, cancelling and errors in it. The native file description metadata uses the same code as the discovery path that was tested. Background reliability on physical Android phones from different makers is still unverified.

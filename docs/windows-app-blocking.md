# Windows app restriction acceptance

These are dated test records. The five-minute override and the **Use other apps** button they mention were removed later in November 2026.

## v1.3.1 escape path regression, 2026-11-14

Candidate `c88d541` replaces the warning-only approach. It minimizes the app in the foreground, checks that this worked, and shows a borderless explanation the size of the monitor that stays on top. A Windows foreground event listener runs only while tracking is on, and polling remains as a fallback. Before acting, native methods check the real foreground PID, executable and user session. Grindset never acts on itself or on desktop, security or recovery processes. Closing, minimizing or moving the active frame cannot uncover the same restricted app. Grindset restores the normal window placement and styles without pulling an allowed app out of the foreground. It checks for expired policies even while Grindset itself is in the foreground. Enforcement does not depend on how idle time is counted.

The acceptance test used two empty Windows Forms executables made for the test, one restricted and one allowed. It did not use Discord chats or normal browser profiles. The rule, the tracking disclosure and real 25-minute focus sessions were saved through the installed UI in an isolated `--local-only --no-alerts` journal. The same journal was then upgraded from the v1.3.0 portable build to the candidate.

- `check-escape.ps1 -Baseline -StartFixtures` failed with exit code 2. The real restricted process came to the foreground and Grindset took the foreground back, but the target was **not minimized**. The restriction screen covered only `[400,216,1520,936]` of a `[0,0,1920,1200]` monitor.
- The candidate minimized the same app and covered exactly `[0,0,1920,1200]`.
- `verify-input.ps1` used real pointer input with safeguards on the test windows, including **Use other apps** followed by switching to another restricted app. Five returns in a row passed. A later run of five returns took 47 to 109 ms each. When Windows refused the foreground to background activation from a script, those attempts did not count as equal to real input.
- `check-alt-tab.ps1` sent a real Alt-Tab from the test restriction window. The foreground went to Explorer, then to the restricted PID, then to Grindset. The restricted app ended up minimized, and the frame covered the whole monitor again.
- `verify-override.ps1` tried closing, closing from the system menu, minimizing, moving and resizing, and all passed. An allowed app got the foreground back with no frame on top of it. Returning to the restricted app blocked it again. Clicking the real five-minute override saved a real expiry time, restored the target, removed the full-screen block and left the target usable through later polling.
- A real session expired during the test, and blocking stopped without any clock change or made-up usage. The next session was started through the normal UI.

Only the test windows were captured. Afterwards the preview and both test apps were closed, the local tracking and alert settings turned off, and the check confirmed no cloud owner was linked. The normal installation, browser bridge, profiles and startup entry were not touched. Raw journals, screenshots and script output are kept locally in the temporary directory `grindset-v1.3.1-acceptance`.

These are real checks of Windows foreground and window management with controlled apps. They do not certify every native client, elevated windows, every combination of monitors and DPI, or reliability on physical Android phones. Windows recovery and deliberate quitting still work. Grindset does not lock down processes or the OS against tampering.

## v1.3.0 desktop and preset checks

Widget, controller and SQLite tests cover the fixed desktop navigation, keyboard shortcuts that do not stop the timer, Rules and Settings with several columns, and the All social media rule. They also cover adding desktop sources by explicit choice without changing existing budgets or focus flags, case-insensitive Windows identifiers and repeated foreground entry callbacks. Goldens cover the desktop workspaces and the unchanged timer layout on compact and mobile screens.

## Native Discord check, 2026-11-14

The first compiled candidate, `bcec3be`, used an isolated journal with `--local-only --no-alerts`. Tracking was turned on through the real disclosure, and the Discord starter was reviewed and saved in the real editor. A separate SQLite read on Windows confirmed the five Discord sources, focus blocking on and the 30-minute limit. No cloud account was linked. The owner's existing installation was already using the normal browser bridge. It was left alone, because this check was about native apps, not websites.

The real Discord process came to the foreground during a real focus session. Grindset showed **Discord is restricted / Focus session in progress**, but Discord stayed in the OS foreground. Requesting focus did not interrupt Discord. The generic window manager focus API threw away Windows' refusal to activate without reporting it.

Candidate `977016c`, from the successful CI run `43586566264`, adds a native operation on the Windows UI thread that activates Grindset's own window. It attaches to the foreground input queue for a moment, restores and raises Grindset, detaches and checks that Grindset's window really came to the foreground. It does not change global foreground lock settings, send fake keyboard input, suspend processes or read other apps' titles or messages. When it fails, it reports the failure.

In a fresh isolated journal, with the same real editor and preset steps, the foreground really moved from Discord PID 25488 to Grindset PID 9844. That is one confirmed real interruption of Discord after the fix. Repeated entries and overrides pass controller and lifecycle tests. Further native attempts at repeats and overrides were inconclusive, because the automation could not bring the Discord window back reliably. They are not recorded as native passes. Nobody looked at or captured Discord chats or private window contents.

Only the test previews were closed. Their local tracking and alert settings were turned off, no cloud owner was ever linked, and the normal installation, bridge and startup entry stayed as they were. Notification scheduling was skipped. Grindset interrupts the foreground app as a voluntary aid. It does not lock processes hard and is not certified on physical devices or across all of Windows. Other clients, elevated apps, workspace boundaries and native repeat and override checks are still separate.

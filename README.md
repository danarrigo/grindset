# Grindset

Grindset is a local-first focus and activity tracker for **Windows**, with browser extensions for Chrome-family browsers and Firefox. **Android is coming soon.** You set daily budgets for distracting apps, set Lock hours and see your recorded usage. It never collects window titles, screenshots or keystrokes.

**[Download the latest release](https://github.com/danarrigo/grindset-releases/releases/latest)** · [Release notes](docs/releases/) · [Public website](https://grindset.now/)

Grindset is personal-use software. It is not a tamper-proof lock, and no physical device has certified it as a blocker. Grindset was called Lockin. On first launch it moves data saved under that name.

![Desktop Rules workspace, rendered from the real app by widget tests](test/goldens/desktop-rules.png)

## Get started

1. Install the Windows x64 installer. Android is coming soon. Until then, each release also has a release-signed Android ARM64 APK as an early test build. To update, install over the existing app. On Android, uninstalling first deletes local data.
2. In **Rules**, pick a suggested app, create an activity, or choose **Social media**. That option gives one combined budget across 21 supported services. Review the rule and save it. Grindset turns nothing on by itself.
3. Turn on tracking in **Settings** and follow the **Setup** checklist there. App blocking on Android also needs the optional Display over other apps permission. On Windows, websites are blocked without the browser extension too. Pairing it is still better: it shows a block page instead of closing the tab, and it knows when a video is playing.
4. Start a focus timer or set up **Lock hours**. Restrictions work only while Grindset and tracking are running.

If Android blocks the installation, keep Play Protect on and report the exact warning and the download source. A successful build or a valid signature does not mean Play Protect approves the app. See [Google's warning guidance](https://developers.google.com/android/play-protect/warning-dev-guidance). Android blocked earlier builds with "This app can request access to sensitive data" because they declared an Accessibility service. The APK no longer declares one. Only the [Google Play edition](docs/play-store.md) does, for optional instant blocking.

Cloud sign-in is optional. Local timers, rules and recorded usage work without an account. Signing in syncs shared rules, daily budgets, schedules, the timezone, the active timer, focus history, confirmed usage, the times of AI passes and study, and the settings for Lock hours, strict mode and earned time. Manual focus selections, profiles and notification preferences stay on each device.

## Features

| Feature | Where and how |
| --- | --- |
| Focus timers | A plain Focus screen with custom durations and manual focus or break starts. Timers resume from their deadlines. A paused focus session ends by itself after 15 minutes. |
| Daily budgets | Link app and domain identifiers into an activity. Overlapping recorded intervals count once, also across devices. |
| Budget warnings | **Settings > Budget warnings**, off by default. It shows an on-screen warning at 80% of a daily budget and sends a system notification where allowed. It warns once per activity per account day and does not change limits or blocking. |
| Lock hours | **Rules > Lock hours**. Several weekday time windows, overnight hours and a visible account timezone. No timer has to run. |
| Strict mode | **Settings > Strict mode**, off by default and shared by all your devices. Turning it on asks first. While a focus session runs or is paused, Lock hours are on, or a rule's limit or set times block, you can't end the session early, loosen or delete rules, or stop tracking from the app. With no earned time left, earned time and the rules that need it can only get stricter. It does not stop you from quitting or uninstalling Grindset. |
| Windows app selection | **Show apps on this PC** lists running and registered apps. You can search and filter the sources, or browse for a local `.exe` without launching it. The list does not include every installed package. |
| Focus profiles | Work, Study, Sleep or custom groups of saved activities. Saving a profile changes nothing. Applying one asks for confirmation and changes only local manual focus flags. Budgets, schedules, earned time and timer deadlines stay the same. |
| Setup checklist | **Settings > Setup** lists each step as done, one tap away, or broken. The steps are tracking, app blocking, the browser extension on Windows and a first rule. Focus shows **Finish setup** until every step is done. |
| Weekly insights | **Activity > Weekly insights**. It shows confirmed trends from one device or all of them, the top apps and sites, and comparisons against current budgets. Missing days show as unknown. Grindset does not fill them with zeroes or compute productivity scores. |
| Data controls | A private export you start yourself, and a reset of this device's data. Reset does not delete cloud records. |
| Updates | The Windows app and the APK from the website check once a day. When a newer version exists, they show it on the Focus page and in a notification. **Settings > App updates > Check for updates** checks right away. The download happens in the browser, and nothing installs silently. Settings warns when the browser extension is out of date. In the Google Play edition, **App updates** opens the Play listing instead. Versions older than v1.2.0 need one manual update to get this feature. |

On Windows, Grindset uses a desktop-sized workspace with a fixed sidebar, Ctrl+1 to Ctrl+5 navigation and screens with several columns. On phones, navigation lives in the Focus menu, and secondary pages have bottom tabs.

### Restriction behavior

- **Windows apps:** Grindset minimizes a restricted app in the foreground and covers its monitor with a borderless explanation. Switching back with Alt-Tab applies the restriction again. Switching to an allowed app restores the normal workspace. Windows recovery controls still work, and you can still quit Grindset on purpose. Grindset does not kill or suspend app processes.
- **Websites:** the paired browser extension shows a block page on hosts your rules cover. Without it, Grindset reads the site from the browser's address bar and closes a blocked tab. See [websites without the extension](docs/windows-address-bar.md). Clients that share a host, such as PWAs, may need a website rule instead of an executable rule.
- **Android:** background tracking is opt-in and runs as a visible foreground service. Blocking is optional. It reads the foreground package from Usage Access, not the screen contents, and covers a restricted app with Display over other apps. A blocked app can show for about a second before the block screen appears.
- **Earned time:** five focused minutes earn one minute, and the balance resets at midnight. Every app or site in a rule that blocks something opens only while you have earned minutes, even when the rule's own allowance has time left. Time in those apps on any device counts the earned minutes down, starting when the app was added to a rule (removing it and adding it again the same day does not restart that), and the rule's limit still applies on top. Rules that only track stay open. A 15-minute break lifts limits, schedules and Lock hours, but those apps still open only while earned minutes last. Strict mode offers no breaks. An AI pass opens its app or site even at zero minutes, and for a Windows program also the other Windows programs of the same service, such as a game and its launcher. Time during an AI pass never counts against earned minutes on any device of the account, but it still counts toward the rule's daily limit. While such a rule exists, the minutes left show on the Focus page next to the minutes earned today. They also show in the title of the Android tracking notification, in the Windows tray tooltip and on the browser extension's toolbar badge.
- A block lasts until its focus session, schedule or day ends, unless you take a break or an AI pass opens the app. An offline device can use up a shared budget before its confirmed records sync.

Activities created before Grindset supported Windows have an **Add desktop coverage** button. It opens an edit for you to review. Grindset never widens sources, budgets or schedules without asking.

## Guides

- [Starter activities, Windows app selection and coverage](docs/rule-presets.md)
- [Lock hours](docs/scheduled-focus-hours.md) · [Focus profiles](docs/focus-profiles.md) · [Strict mode](docs/strict-mode.md)
- [Setup checklist](docs/setup-checklist.md) · [Recorded weekly insights](docs/recorded-insights.md)
- [Browser extension](docs/browser-extension.md) · [Android runtime](docs/android-runtime.md)
- [Completion notifications](docs/completion-alerts.md) · [Budget warnings](docs/budget-warnings.md)
- [Data controls](docs/data-controls.md) · [Shared sync](docs/shared-sync.md)
- [Packaging and update compatibility](docs/packaging.md) · [App updates](docs/app-updates.md)

## Reliability and privacy limits

Automated builds and tests do not certify behavior on real devices. Controlled Windows checks cover the restriction screen, returning with Alt-Tab and scheduled blocking without a timer. Other checks are still separate: background recovery on physical Android phones from different makers, native clients and multiple monitors in full, and whether Windows notifications actually appear. OS permissions, notification settings, force-stop, quitting or uninstalling can all stop a consumer app. A notification request that succeeds does not prove the notification appeared.

See [Windows acceptance](docs/windows-app-blocking.md), [Android evidence](docs/android-runtime.md) and [completion alert evidence](docs/completion-alerts.md). No trusted certificate signs the Windows installer. Never turn off security software to run it. Stable Android release APKs keep the owner's signing key. Short-lived CI debug APKs do not, so they cannot update a release install.

Cloud usage holds app and domain identifiers and timestamps, and the server deletes it after 30 days. It never holds full URLs, window titles, screenshots, keystrokes or executable paths. App selection reads static metadata from the executable, not window contents, and rules never store installation paths as identifiers. Automatic Android app data backup is off. You start every export yourself, and exports stay private. Local history stays tied to the first cloud account it synced with, so export or reset before you switch accounts. See [data controls](docs/data-controls.md).

## Development

Use a stable Flutter release that satisfies [pubspec.yaml](pubspec.yaml). The checked-in UI goldens use Flutter **3.47.9** with Dart **3.13.7**.

On Linux, `flutter test` also builds the tray package's native library. That needs a C++ compiler, `pkg-config` and the GTK 3, X11 and Xi development packages. On Debian and Ubuntu, install `pkg-config libgtk-3-dev libx11-dev libxi-dev`.

```sh
flutter pub get
flutter analyze
flutter test
node --test extension/*.test.js test/site/*.test.mjs test/tool/*.test.mjs
```

Windows builds need Flutter on Windows, the Visual Studio workload Desktop development with C++, and Developer Mode for plugin symlinks. Flutter on Linux cannot build the Windows executable. Android builds need the Java and Android SDK toolchain wherever Flutter runs. The project pins win32 5.x and the plugins that depend on it on purpose. Upgrade them together and test native behavior again.

For isolated native tests, run with `--data-dir=<owned-test-folder> --local-only --no-alerts`. These flags skip the normal journal, cloud and auth storage, and OS alert requests. They do not weaken Windows security or change how sign-in starts. Never test a reset against a personal installation.

### Optional Supabase setup

For a new project, apply the [migrations](supabase/migrations/) in filename order. For the existing deployment, read the [deployment history](docs/supabase-deployment.md) before you replay any migration. Copy `config.example.json` to `config.local.json`, which git ignores. Fill in only the project URL and the **public publishable or anon key**, never a service-role key. Run with `--dart-define-from-file=config.local.json`. The hosted project owns email confirmation delivery and its redirect settings. See the [deployment guidance](docs/supabase-deployment.md).

[GitHub Actions](.github/workflows/verify.yml) checks Flutter, the extension and site behavior, migrations and RLS on a real PostgreSQL, and native builds. Widget tests and OS channel mocks do not prove that notifications appear or that background work stays reliable. Review regenerated goldens before you accept them. The linked guides and release notes hold the detailed evidence for each feature and the checks still open. They contain no made-up device data.

## Licensing

Grindset bundles Inter under its [SIL Open Font License](assets/fonts/OFL.txt). Symbols come from the licensed Flutter Cupertino Icons package, not a proprietary Apple font. The logos of other services in `site/public/logos/` belong to their owners. The rest of this repository is released under the [MIT License](LICENSE). The [distribution repository](https://github.com/danarrigo/grindset-releases) holds the release files and the update feed.

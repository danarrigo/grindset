# Starter rules, search and desktop coverage

Rules offers nine category starters, built from the app catalog in `lib/core/service_catalog.dart`. The categories are Social media, Messaging, Video and streaming, Games, Shopping, News and reading, AI chat, Dating, and Music and audio. Rules also offers 17 single-app starters: Instagram, YouTube, TikTok, Reddit, X, Facebook, Snapchat, Twitch, Discord, WhatsApp, Telegram, Signal, Messenger, LinkedIn, Pinterest, Threads and Bluesky. A category rule covers the catalog's services in that category. It does not cover every service or unofficial client. Browsers, work apps and everyday tools have no category starter.

Select a starter and review its sources, the suggested **30 minutes per day** and **While I'm focusing**, then save. Grindset saves and enforces nothing by itself. Tracking and OS permissions stay opt-in. Each single-app rule has its own budget. A category rule has one combined budget, and overlapping usage across its sources and devices counts once. Single-app restrictions that already exist still apply next to it. No repeating schedule is set by default. Focus block flags stay on each device, and daily budgets and schedules sync.

## Choosing apps and websites

Search by the name people know, such as **Google**, **ig**, **twitter** or **netflix**. Results come from these places:

- **The built-in service list** in [`lib/core/service_catalog.dart`](../lib/core/service_catalog.dart). It has about 150 popular services, each with its websites, Android app, Windows app and nicknames. The list ships with the app and works offline.
- **Whole companies**: **All of Google**, **Microsoft**, **Meta** and **Amazon** add every listed service in one tap. Expand one to untick parts, for example Gmail. Unticking a part removes only what that part covers. Website rules include subdomains, so keeping `google.com` still covers Gmail on `mail.google.com`. Whole browsers are never part of a company.
- **Apps on this device**: apps this device has used, and on Windows the apps found with **Show apps on this PC** or **Browse**. Picking a known service here adds all of it.
- **Exactly what you typed**: a website such as `example.com`, or an app ID such as `android:com.example` or `windows:app.exe`. Enter adds the top result.

An app shows its own icon when it is installed on this device. Android reads the icon from the package manager. Windows reads it from the running process or its App Paths registration and never searches the disk. Otherwise Grindset shows the website's own logo, which it asks that site for directly, never an icon service, and keeps for 30 days. Everything else shows a letter tile.

**Lock hours** opens an editor for the schedule alone. See [Lock hours](scheduled-focus-hours.md).

On Windows, **Show apps on this PC** reads visible running apps and App Paths registrations when you ask, on a thread separate from the UI. Labels come from the executable's version metadata, never from window titles. **Browse** selects an executable without launching it, and Grindset saves only its file name, not its path. The list does not include every installed package. Grindset may not be able to read elevated apps. Launchers can run a different executable in the foreground, and Store apps and PWAs may share hosts. The list leaves out Windows recovery and system hosts and Grindset itself. Choosing an app does not give consent to tracking and does not save a rule.

## Windows apps

The Discord starter includes `windows:discord.exe`, `windows:discordptb.exe` and `windows:discordcanary.exe`. Telegram includes `windows:telegram.exe`, and Signal includes `windows:signal.exe`. WhatsApp includes two process names, `windows:whatsapp.exe` and `windows:whatsapp.root.exe`. Each identifier belongs to that app's own executable, never to a shared browser or WebView host. Matching ignores case for Windows executables and respects case for Android packages.

Windows tracking must be on, and a focus, budget or schedule restriction must be active. When a restricted native app comes to the foreground, Grindset minimizes it. Grindset then covers that app's monitor with a borderless restriction screen that has no desktop navigation and no title bar to drag. Closing or minimizing the restriction frame does not dismiss it. Foreground events trigger a check at once, and polling remains as a fallback. Switching back to a restricted app with Alt-Tab blocks it again. **Back to work** dismisses the explanation but keeps the rule. A blocked app stays blocked until its focus session, schedule or day ends, unless you take a break or an AI pass opens it. Switching to an allowed app restores the normal Grindset window and drops it from the top. Enforcement still depends on your cooperation. Grindset does not end processes or protect against tampering or uninstalling, and Windows recovery controls and quitting on purpose still work. When an app refuses to minimize, Grindset reports it as not blocked instead of claiming it is locked.

Grindset does not add sources to older saved rules without asking. Matching has a few exceptions, listed as `_companions` in [`lib/core/activity.dart`](../lib/core/activity.dart). A rule for an app also covers the process that owns its window, such as Steam's `steamwebhelper.exe`, and a rule for a service that moved also covers its new address or app, such as `copilot.com`. **Add desktop coverage** on a recognized rule opens its normal editor with the missing Windows identifiers already selected. Saving keeps its ID, name, budget, schedules and local focus flag. Cancelling leaves it as it was. The editor shows readable labels, a search box and the selected sources first.

The known Windows names were checked against [Discord testing clients](https://support.discord.com/hc/en-us/articles/360035675191-Discord-Testing-Clients), [Telegram's installer source](https://github.com/telegramdesktop/tdesktop/blob/dev/Telegram/build/setup.iss) and [Signal Desktop](https://github.com/signalapp/Signal-Desktop). Other or repackaged clients may use other identifiers. In that case, pick the app as it was observed on the device. Grindset does not block Store apps and PWAs that use a shared browser host by executable name.

## Websites and Android

Website rules include subdomains. On Windows they work with the paired browser extension or, without it, through [the browser's address bar](windows-address-bar.md). On Android, blocking needs tracking and the optional Display over other apps permission. A starter does not claim an app is installed. It does not invent usage, grant permissions or look at page or screen contents. The catalog ships with the app. While you choose suggestions, the only network requests are to the listed websites, for their logos.

The identifiers in [`lib/core/rule_presets.dart`](../lib/core/rule_presets.dart) are the source of truth. The main Android packages were checked against the publishers' Google Play listings:

| Activity | Android package |
| --- | --- |
| Instagram | [com.instagram.android](https://play.google.com/store/apps/details?id=com.instagram.android) |
| YouTube | [com.google.android.youtube](https://play.google.com/store/apps/details?id=com.google.android.youtube) |
| TikTok | [com.zhiliaoapp.musically](https://play.google.com/store/apps/details?id=com.zhiliaoapp.musically), [com.ss.android.ugc.trill](https://play.google.com/store/apps/details?id=com.ss.android.ugc.trill) |
| Reddit | [com.reddit.frontpage](https://play.google.com/store/apps/details?id=com.reddit.frontpage) |
| X | [com.twitter.android](https://play.google.com/store/apps/details?id=com.twitter.android) |
| Facebook | [com.facebook.katana](https://play.google.com/store/apps/details?id=com.facebook.katana) |
| Snapchat | [com.snapchat.android](https://play.google.com/store/apps/details?id=com.snapchat.android) |
| Twitch | [tv.twitch.android.app](https://play.google.com/store/apps/details?id=tv.twitch.android.app) |
| Discord | [com.discord](https://play.google.com/store/apps/details?id=com.discord) |
| WhatsApp | [com.whatsapp](https://play.google.com/store/apps/details?id=com.whatsapp) |
| Telegram | [org.telegram.messenger](https://play.google.com/store/apps/details?id=org.telegram.messenger) |
| Signal | [org.thoughtcrime.securesms](https://play.google.com/store/apps/details?id=org.thoughtcrime.securesms) |
| Messenger | [com.facebook.orca](https://play.google.com/store/apps/details?id=com.facebook.orca) |
| LinkedIn | [com.linkedin.android](https://play.google.com/store/apps/details?id=com.linkedin.android) |
| Pinterest | [com.pinterest](https://play.google.com/store/apps/details?id=com.pinterest) |
| Threads | [com.instagram.barcelona](https://play.google.com/store/apps/details?id=com.instagram.barcelona) |
| Bluesky | [xyz.blueskyweb.app](https://play.google.com/store/apps/details?id=xyz.blueskyweb.app) |

Catalog, widget, controller and SQLite tests cover combined accounting, picking native sources, adding coverage to older rules by explicit choice, keeping custom rules, cancelling, and the desktop and mobile layouts. Reliability on native and physical devices is separate from these tests.

# App updates

Settings > **App updates > Check for updates** exists from v1.2.0. Older installations need one manual update to get the button.

The Google Play edition has no check and no website download. Its **App updates** section says that Google Play installs its updates, and its **Open in Google Play** button opens the Play listing. The website APK has a different package name, so it would install next to the Play app as a second app without its data. Google Play's policy also lets its apps update only through Play.

A check reads the installed version with `package_info_plus`, then fetches the public HTTPS feed without signing in. It sends no account credentials, usage or device identifiers. The comparison uses the numeric stable version and ignores the build suffix of the installed app. It never offers an equal or older version. A failed check shows an error, not "up to date". Nothing is forced.

## Daily check

While Grindset runs, the Windows app and the website APK also read the feed on their own, at most once a day. The Google Play edition, the `play` flavor, does not. Play updates it, and the website APK cannot replace it. A request that never reaches the server does not count, and Grindset retries it after an hour. Any answer counts as the day's read, even a broken one.

When a newer version exists, the Focus page shows a card with **Download update** and a dismiss button. A dismissed version stays hidden until a newer one appears. Each version also sends one system notification with **Download update**. On Android this needs notification permission, which the check never asks for. If notifications are blocked, the next day's read tries again. Both buttons open the same browser download as Settings. The device stores the time of the last read, the offered version and which versions were dismissed or announced.

## Browser extension

The extension sends its manifest version with each rules request to the local bridge. **Settings > Tracking > Browser extension** shows a warning while a paired extension that reported in the last 75 seconds is older than the app. The warning links to the release page for the app's version. Extensions up to 1.6.30 send no version, so they count as older. In Chrome and Edge, the extension does not update itself: replace its folder and reload it. In Firefox and Zen, it updates through addons.mozilla.org.

An available release shows its notes. **Download update** opens the external browser to download the Windows x64 installer or the Android ARM64 APK from the fixed public distribution repository. The feed supplies only the version and the notes, never a URL to open. The OS or the user must run or approve the installation. Grindset does not download packages itself, does not install silently, and asks for no Android package install permission.

Install over the existing release to keep your data. The Android package name and signing key, and the Windows app and storage names, stay the same. Android's package installer checks the signing key, so the release APK cannot replace a debug preview signed with a different key. Export your data before you change the installation or the signing key. Windows installers are still unsigned. Never bypass security protections to install an update.

## Publication

- App and website source: `danarrigo/grindset`, public under the MIT License. Vercel publishes `site/` as grindset.now.
- Release files and feed: `danarrigo/grindset-releases`. Never copy ignored config, credentials or signing material there.
- Feed: `https://grindset.now/latest.json`, schema `1`, with a stable `version` and plain-text `notes`. `site/vercel.json` serves it from `grindset-releases`, so a merge that changes `site/latest.json` announces nothing yet.
- Keep earlier releases, so clients with a cached feed can still download the version it lists. Public distribution does not mean any store reviewed the app or that blocking is certified.

A push to `main` whose `pubspec.yaml` version has no release yet publishes one. The **Verify and build** workflow first runs every check. Then it uploads the signed APK, the unsigned Windows installer and the extension files, downloads them again to check their checksums, and only then updates the feed. The version bump is the step the owner approves. GitHub credentials stay in the workflow, never in clients or the feed.

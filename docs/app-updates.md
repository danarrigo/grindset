# App updates

Settings > **App updates > Check for updates** is available from v1.2.0. Older installations need one manual update to gain the button.

The Google Play edition has no check and no website download. Its **App updates** section says Google Play installs its updates and offers **Open in Google Play**, which opens its Play listing. The website APK has another package name, so it would install beside the Play app as a second app without its data, and Google Play's policy lets its apps update only through Play.

Checks load the installed version using `package_info_plus`, then anonymously fetch the public HTTPS feed. They do not send account credentials, usage or device identifiers. Numeric stable-version comparison ignores the installed build suffix and never offers equal/older versions. A failed check remains an error, not an up-to-date result. Nothing is forced.

## Daily check

While Grindset runs, the Windows app and the website APK also read the feed themselves, at most once a day. The Google Play edition (`play` flavor) does not: Play updates it, and the website APK cannot replace it. A request that never reaches the server is not counted and is retried after an hour; any answer, a broken one included, counts as the day's read.

A newer version shows a card on the Focus page with **Download update** and a dismiss button. A dismissed version stays hidden until a newer one appears. Each version also raises one system notification with **Download update**; on Android it needs notification permission, which this check never asks for, and if notifications are blocked the next day's read tries again. Both buttons open the same browser download as Settings. The time of the last read, the offered version and what was dismissed or announced stay on the device.

## Browser extension

The extension sends its manifest version with each rules request to the local bridge. **Settings > Tracking > Browser extension** warns while a paired extension heard from in the last 75 seconds is older than the app, and links the app version's release page. Extensions up to 1.6.30 send no version and count as older. The extension does not update itself: replace its folder and reload it.

An available release shows its notes. **Download update** uses the external browser to download the Windows x64 installer or Android ARM64 APK from the fixed public distribution repository. The feed supplies only the version/notes, not arbitrary launch URLs. The OS/user must run or approve installation. This is not an in-process package downloader or silent installer and requests no Android package-install permission.

Install over the existing release to retain data. The Android package and signing key and the Windows app/storage identities remain stable. Android's package installer enforces its signing identity; differently signed debug previews cannot be replaced by the release APK. Export before changing installation/signing identity. Windows installers remain unsigned. Never bypass security protections to install an update.

## Publication

- Private app source: `danarrigo/grindset`.
- Public website, feed and binaries: `danarrigo/grindset-releases`.
- Website source: `site/` in the private repository, copied as the public repository's root. Never copy the app repository, ignored config, credentials or signing material there.
- Feed: `https://grindset.now/latest.json`, schema `1`, stable `version`, plain-text `notes`.
- Publish and verify all public release assets before updating `latest.json`. Retain previous releases so clients with a cached feed can still download their advertised version. Source remains private; public distribution does not imply store review or continuous enforcement certification.

The existing manual Verify workflow builds and verifies the retained-key Android APK and the unsigned Windows installer. Release publication is an explicit owner-approved operation, not a new automated control plane. GitHub credentials remain in the publishing environment, never in clients or the feed.

# Windows browser integration

The unpacked Manifest V3 extension in `extension/` works with Chrome and Edge on Windows. It needs the Windows app running and explicit consent to tracking. For Firefox, each release publishes it on addons.mozilla.org as [Grindset for Windows](https://addons.mozilla.org/en-US/firefox/addon/grindset-for-windows/).

## Firefox and Zen

The same extension runs in browsers based on Firefox: Firefox 128 or newer, Zen, LibreWolf, Floorp and Waterfox. Its manifest names a service worker for Chrome and a module background script for Firefox, and each browser uses its own. A browser based on Firefox reports itself as `firefox`. Its heartbeat counts while any of these browsers' executables is in front, because the extension cannot tell them apart. The app accepts `moz-extension://<uuid>` origins as well as Chrome and Edge extension IDs.

Release builds of Firefox, and Zen, install only extensions Mozilla has signed. The release job submits each version to the add-on's AMO listing with `web-ext sign --channel listed`, using the `AMO_JWT_ISSUER` and `AMO_JWT_SECRET` secrets. It waits up to 30 minutes for approval and attaches the signed `grindset-<version>-firefox.xpi` to the release. Mozilla signs a version only once, so a rerun reuses the published `.xpi`. If approval takes longer, a rerun cannot submit the version again: download the signed file from the Developer Hub and attach it to the release by hand. Installed copies update through AMO. The manifest has no `update_url`, because AMO refuses listed versions that set one. 1.6.34, the only unlisted release, still checks `https://grindset.now/firefox/updates.json`, which the release job keeps writing so those copies move to the listed version. An unsigned copy can only be loaded temporarily from `about:debugging`, until the browser restarts. Firefox grants access to sites when asked, so pairing asks for it first.

## Pairing

1. Open `chrome://extensions` or `edge://extensions`, turn on Developer Mode and load the repository's `extension/` folder. In Firefox or Zen, open the release's `grindset-<version>-firefox.xpi` and confirm the install.
2. In Grindset, open **Settings > Tracking** and press **Pair** next to Browser extension.
3. Open the extension's options and enter the six-digit code. The code expires after five minutes and allows five wrong attempts. If you use both Chrome and Edge, pair each one.
4. Turn on tracking in Grindset. Add website sources such as `web:youtube.com` in Rules. A host rule includes its subdomains. Do not enter a full URL, a path or a wildcard.

The app listens on IPv4 loopback port 47831. Pairing creates a random 256-bit bearer token. Grindset stores it in the local journal and the extension stores it in its own trusted storage, never in cloud usage records. Every later request needs the token. Pairing and requests that change data also need a Chrome or Edge extension origin, and Grindset always rejects web page origins. Chrome can leave out `Origin` on privileged extension GETs, so only the signed-in, read-only `/v1/rules` route accepts a request without it. **Disconnect** in Settings replaces the token, which disconnects every paired browser. [Strict mode](strict-mode.md) refuses it while locked. Loopback authentication does not protect against malware running as the same Windows user.

If connection requests time out while Grindset is running, check whether the browser sends loopback traffic through a proxy. The bridge needs a direct connection to `127.0.0.1:47831`. Do not turn off browser security in general or remove your normal proxy settings.

## Collection and restrictions

The extension takes the host of the active tab from Chrome's API and normalizes it. Only that host, the browser identifier, the extension's version, and whether the page has focus and is playing media cross the bridge. The version travels in the query of the rules request. Apps up to 1.6.30 ignore it. Settings warns when the extension is older than the app. See [app updates](app-updates.md#browser-extension). Full URLs, titles, text and media metadata are never sent or stored. The content script checks whether audio or video is playing, without collecting text or media content.

A heartbeat counts only when the native foreground process is the matching browser. A website interval ends at the last confirmed heartbeat and expires after 12 seconds without an update. Grindset never extends it across a disconnection or a period with tracking off. Browser app intervals and website intervals overlap, so device totals take their union instead of adding both. The native idle probe and the playback state of the foreground page keep video in the foreground counted.

Policy refreshes use the real Dart evaluator for focus, budgets and schedules. Declarative navigation rules and checks on the active tab interrupt restricted domains. This also covers pages already loaded when a rule starts. The interruption page has no override, so the site stays blocked until its rule ends, unless the person asks an AI for a few minutes there and gets them. The blocked tab keeps the interrupted URL, path and query included, in the fragment of its own address (`blocked.html#<site>|<url>`), so opening the site again after the block or an AI pass returns to that page. The URL stays in that tab and the browser's own history. Only the hostname is ever sent to Grindset.

While a rule blocks something, the app sends the earned minutes left with the policy, and the toolbar badge shows them in grey. During an AI pass, the badge shows the pass's minutes in green instead. The badge changes when the policy refreshes.

If the native app disconnects, the extension keeps its last policy while the app may only be restarting, and clears it once at least three requests in a row have failed over 30 seconds or more. Until then the interruption page says that the site opens again shortly and does not offer to open it. The foreground page polls every five seconds, and the fallback alarm in the service worker fires every 30 seconds. Do not promise that blocking lifts instantly, that it resists tampering, or that it works after the browser or extension is closed. Turning off the extension bypasses it. Incognito access stays off unless the user turns it on. This protocol cannot tell several profiles of the same browser apart.

## Verification

`node --test extension/*.test.js` checks parsing the host only, matching domains, compiling the declarative policy, the toolbar badge, and that the extension ignores an old app's override list. `flutter test test/browser_bridge_test.dart` runs the real loopback HTTP server and pairing. It also covers rejecting metadata, the real controller and SQLite journal, stale observations, native foreground checks and accounting across stop and resume. Windows activity tests mock the OS channel but not the policy or the journal.

The five-minute override in the tests below was removed on 2026-11-19.

### Native evidence, Windows build `bc929b5`

The real Chrome 157 loaded the unpacked extension in a separate profile, against the compiled Windows app and an isolated journal. The test used a token fixture paired in advance, so it does **not** cover the full pairing flow a user goes through.

Checks through the real extension and native HTTP server confirmed these points:

- Signed-in policy reads returned 200, and Chrome installed two native domain restrictions.
- A restricted tab that was already open got interrupted without being loaded again.
- The real override button reopened only the root of the domain. The saved override covered `web:example.com`, and `example.net` stayed restricted.
- A heartbeat with a full URL and page metadata was rejected with 400. The rejected marker did not appear in the SQLite journal or the WAL, and no interval source looked like a URL.
- After the native test process quit, the extension removed its dynamic restrictions. After an eight-second wait, the site that had been restricted loaded normally. A navigation right away can race the policy removal, so blocking does not lift instantly.

The run in a real browser found a bug with a missing `Origin` that the original HTTP fixtures did not cover. Chrome leaves out `Origin` for privileged GETs. The native app now accepts that only for signed-in `/v1/rules` reads. Regression tests keep the origin checks for pairing, requests that change data and web page requests. The full suite of 69 Flutter tests, four extension policy tests, the SQL suite and both native CI builds pass with this fix.

The test profile needed a direct loopback connection instead of its default proxy route. No normal browser proxy or security settings changed.

Native Chrome could get the foreground for a moment but could not keep it through the sampling check. No confirmed website intervals were recorded, so this run does not prove website accounting works end to end. Still open are longer checks of foreground, media, idle and screen lock, native checks in Edge and checks on physical devices. These checks do not show that a store would accept the extension.

### Pairing acceptance, 2026-11-13, Windows build `4791d85`

The unsigned Windows build from the successful CI run `43363379837` ran with a fresh isolated `--data-dir`. Selecting **Pair browser extension** in the real Settings UI showed a new code. Chrome `157.0.8103.52` loaded the unchanged extension in a separate headless profile through its extension debugging API. Entering that code in the real `setup.html` form returned **Paired. Tracking and rules follow the Windows app.** The test used no token fixture paired in advance and no direct pairing HTTP request.

This confirms the native screen that shows the code and the pairing path through the extension form, worker and bridge. It does not cover loading the extension by hand in a visible browser, Edge, website accounting over time in the native foreground, or enforcement. The normal Chrome profile and proxy settings did not change.

### Chrome with a window: accounting, idle and video, 2026-11-13, `14b597f`

The real Windows build from CI run `43403540374` paired through its displayed code and the real extension setup form in Chrome `157.0.8103.52` with a visible window. CDP served a test page on `example.org` locally. The page showed a real muted canvas video that could be paused or playing. CDP loaded the extension and controlled only this test profile. The test used no token fixture, no made-up journal interval, no change to a normal profile and no security exclusion.

Native foreground PID checks and SQLite snapshots confirmed a fresh `web:example.org` interval that kept growing. A first idle attempt was blocked on purpose after Windows input reset the idle clock, and it did not count as a pass. The retry, which had a time limit, saw Chrome still in front with native idle at `207906 ms`. Website counting had stopped at the last confirmed heartbeat, `10:52:56.447 UTC`.

Starting the muted video in the foreground, without Windows input, resumed website counting from `10:53:31.931` to `10:53:51.442 UTC`, even though native idle was over three minutes. Pausing the video left that interval unchanged after another 15 seconds. This confirms the path that combines Windows idle with playback on the foreground page. It does not cover GSMTC or audio from desktop players, or screen lock boundaries.

Edge `157.0.4341.46` with a visible window also paired through the real setup form. Its accounting attempt did not pass. A popup for automatic sign-in and sync with the OS account took the foreground instead of the test page. Nobody accepted sync, and nobody looked at personal browsing data. The attempt was stopped and only its isolated profile and cache were removed. Normal browser profiles and Windows account settings did not change. That run did not pass Edge acceptance without an account. Loading the extension by hand through the browser UI, media from desktop players and screen lock checks are still separate.

### Follow-up on blocking and overrides, 2026-11-13

Chrome `157.0.8103.52` and Edge `157.0.4341.46`, both with visible windows, passed the real restriction page and five-minute override flow against the native Windows app. The existing test activity already had six minutes of real observed website usage. Its budget was lowered from 30 minutes to one minute through Rules for the test, without inventing intervals or injecting browser policy.

Each browser loaded the unchanged extension and paired through the code shown in the app and the real setup form. Chrome interrupted `example.org` with **Daily budget reached**. Its real override button reopened exactly `https://example.org/` and dropped the test path and query, while `example.net` stayed blocked. Edge then interrupted `example.net` on its own, and its override reopened exactly `https://example.net/`. Extensions loaded through browser debugging did not survive the earlier restart. So one navigation without an extension worker was thrown out and not counted as an enforcement failure.

In Edge, the identity it linked automatically was signed out only through the test profile's own Settings and confirmation screen. The profile then offered **Sign in**, not **Sign out**. Normal profiles and Windows account policies were not touched. The earlier count of cached accounts was not taken as proof of an active sign-in. Both test browsers were closed and the Edge test profile removed afterwards. During cleanup, the temporary budget went back to 30 through an RPC signed in as the owner and checked against the revision. This confirms blocking and overrides work in both browsers. It does not cover full native accounting in Edge or every onboarding path.

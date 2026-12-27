# Google Play edition

The `play` flavor is on Google Play as `app.grindset`. It is the website APK plus optional instant blocking, which uses an Accessibility service. The website APK, the `sideload` flavor with ID `app.grindset.sideload`, stays separate. It was `app.lockin.lockin` until the rename, which Android treats as a different app, so a phone with the old APK installs the new one beside it and keeps the old app's local data there. Play signs its builds again with its own key, so neither app can update the other. In the Play edition, Settings > App updates opens the Play listing instead of the website download. See [App updates](app-updates.md).

Every signed CI run builds the upload file, `app-play-release.aab`, signed with the release key. A run that publishes nothing keeps it on a draft release named `ci-<run>-signed`. With Play App Signing, that key is the upload key, and Google holds the app signing key.

## Before the first upload

- Privacy policy: https://grindset.now/privacy/
- Account deletion on the web: https://grindset.now/delete-account/
- Apply the `delete_account` migration, `supabase/migrations/202611180001_delete_account.sql`, to the hosted project first. Without it, both ways of deleting an account fail and delete nothing.

## Store listing

- **App name:** Grindset - Focus & App Blocker
- **Short description, 80 characters at most:** Focus timer, screen-time limits and app blocking. No ads, no tracking.
- **Full description:**

  Start a focus session, and Grindset blocks the apps you chose until it ends. When it ends, start a break with one tap.

  - Focus timer with breaks, and lengths you choose
  - Block apps during focus, on a schedule, or once you reach a daily limit
  - Pick what to block by name. Search "Google" or "TikTok", or pick from the apps on your phone
  - See how long you spend in each app, per day
  - Optional instant blocking covers a blocked app the moment it opens
  - Optional account to sync rules, focus and usage with Grindset on Windows, which also blocks websites

  Grindset works without an account and has no ads or analytics. It records which app was in use and for how long, never what is on your screen or what you type.

  Instant blocking uses Android's Accessibility service, and only if you turn it on. It reads only the name of the app that opened, so it can block it at once. It does not read screen content or act for you.

- **Category:** Productivity.
- **Contact email:** your developer email.

## App content answers

**Accessibility, under Sensitive permissions > Accessibility API:**

- Core feature: blocking distracting apps the user chose, during focus sessions, schedules and limits.
- Not an accessibility tool. `isAccessibilityTool=false`.
- Data read: only the package name of the app in front, from window state change events. `canRetrieveWindowContent=false`, so the service reads no screen content. It performs no actions.
- Prominent disclosure: the "Turn on instant blocking?" dialog with "Agree and continue", shown before Android's Accessibility settings open.
- Video, if Google asks for one: Settings > Instant blocking > Turn on, the disclosure, Agree, turning it on in Android settings, starting focus, then opening a blocked app and seeing the block screen.

**Foreground service, special use:** keeps focus sessions, limits and blocking running while other apps are open. The user can see it and stop it from the notification.

**Exact alarms:** the alert at the end of focus and break must fire on time.

**Data safety:**

| Data type | Collected | Shared | Why | Optional |
| --- | --- | --- | --- | --- |
| Email address | Yes, with an account only | No | Account management | Yes |
| App interactions: the app or site in use, and times | Yes, with sync only | No | App functionality | Yes |
| Other user-generated content: rules and focus history | Yes, with sync only | No | App functionality | Yes |
| Other user-generated content: the reason typed for the AI check | Yes, only when sent, and not stored | DeepSeek answers it | App functionality | Yes |

Encrypted in transit: yes. Users can request deletion: yes, in the app and at the web link above. No ads and no analytics. In Play's terms, data that stays on the device is not "collected".

**Other forms:** Ads: none. Target audience: 13 and over. Content rating questionnaire: a utility with no content shared between users. Government, financial and health features: none.

## Releasing

A new personal developer account must run a closed test before production. At least 12 testers must stay opted in for 14 days in a row. Each release uploads its bundle to the closed testing track by itself, through `tool/play_upload.sh`. Add the testers' Google accounts as an email list. Share the opt-in link and keep at least 12 testers opted in for all 14 days. Then apply for production access in the Console.

Each upload needs a higher `versionCode` than the one before. It is the run number of **Verify and build**, which only goes up.

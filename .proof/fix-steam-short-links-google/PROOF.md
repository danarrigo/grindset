## Proof
**Verification level:** 2 Standard - user-facing behaviour across several files.

### Tasks
| Task | Result |
|---|---|
| Steam and Xbox include their second process | Done |
| Rules saved earlier cover it, one direction, any letter case, real process name kept | Done |
| Both processes show as "Steam" or "Xbox", in one row in Activity | Done |
| An existing Games rule is not offered Games again | Done |
| AI time on the five redirecting addresses opens both | Done |
| One pass stored per approval, for the destination; the person sees the name they asked about | Done |
| Extension gets a consistent answer, with no extension change | Done |
| Both blocked again when the pass ends; other sites and Android apps as before | Done |
| Meet, Calendar and Classroom are their own services, outside the Google family | Done |
| Android package ids checked against their Google Play pages | Partial - play.google.com is blocked here, so I only saw each listing in web search results |
| Other google.com subdomains show their own address | Done |
| Limiting one of these covers only that site or service | Done |
| Saved google.com rules unchanged; the editor says what they cover | Done |
| New tests shown to fail on the old code | Done |
| Docs lines that became wrong | Done - one line in rule-presets.md; nothing in browser-extension.md became wrong |

### Tests
- A saved rule holding only Steam's (or Xbox's) old app name blocks and counts the second process, but not the other way round.
- For all five address pairs, asked on either side: both open, one pass is stored for the destination, the extension's answer names it, and both block again afterwards. The test goes through the same local connection the extension uses.
- Limiting Meet, Calendar, Classroom or an unknown Google site leaves Docs, Gmail and google.com alone.
- The editor shows the Google sentence, hides it when Google Search is removed, and fits a 320 px screen with 200% text.
- Activity shows one Steam row, today and weekly.
- A Games rule or "All of Microsoft" rule saved earlier still reads as complete.
- 28 new tests. On the old code 24 of them fail. Two more (Games suggestion, company row) fail when only their safeguard is removed. The last two guard behaviour that must not change.
- Totals: 623 passed, 0 failed, 1 skipped (before the change: 595 passed, 1 skipped).

### UI changes
Screenshots are in this folder: before and after at 1280x900, 390x844, and 390x844 with large text.

### Checks
| Check | Command | Result |
|---|---|---|
| Analysis | flutter analyze | No issues |
| Tests | flutter test | 623 passed, 1 skipped |
| CI on the code commit | Verify and build | Passed: checks, database, website, Android, Windows. Release, signing and live cloud jobs skipped |

### Files changed
- `lib/core/activity.dart` - second-process matching and the redirecting addresses.
- `lib/core/service_catalog.dart` - new processes and services; google.com no longer names its other subdomains.
- `lib/app_controller.dart` - passes are stored for the destination; Steam's second process is named "Steam".
- `lib/core/weekly_insights.dart`, `lib/ui/home/activity_page.dart` - one row per app.
- `lib/ui/rule_starters.dart`, `lib/ui/rule_editor.dart` - older rules still read as complete; the Google sentence.
- `docs/rule-presets.md` - says saved Steam and Xbox rules now cover the second process.
- Five files under `test/` - the new tests.

### Check it yourself
1. On Windows with an old Steam rule, open Steam during a focus session: its window is blocked, and Activity shows one "Steam" row.
2. Block YouTube, open a youtu.be link and ask the AI for time: you return to the link and land on youtube.com, which opens.
3. Visit meet.google.com, then press Limit on its Activity row: docs.google.com stays open.
4. Edit a Google Search rule: the sentence appears under the apps list.
5. Open these and confirm each is Google's app: https://play.google.com/store/apps/details?id=com.google.android.apps.tachyon , https://play.google.com/store/apps/details?id=com.google.android.apps.meetings , https://play.google.com/store/apps/details?id=com.google.android.calendar , https://play.google.com/store/apps/details?id=com.google.android.apps.classroom

### Not verified & risks
- Play pages were not opened directly.
- Nothing was run on a real Windows PC, Android phone or browser. The two process names are taken from the task, and screenshots are test renders.
- Devices not yet updated do not count time in Steam's or Xbox's second process. Release this as a minor version and update all devices together.
- AI time asked for Steam's window does not also open `steam.exe` itself, because matching is one direction.
- maps.google.com now shows under its own address, not "Google Search", as it is a subdomain the catalog does not know.
- `docs/strict-mode.md` still says a pass opens one site; a short link now opens its pair. Left alone because only two doc files were in scope.
- A pass already running during the update keeps its old behaviour until it ends.

### Decisions & assumptions
- Google Meet includes both Android apps Google lists: "Google Meet" and "Google Meet (original)".
- The redirect mapping applies to the exact address (with or without www), not other subdomains.
- Weekly insights also merges the two processes, since it is part of Activity.
- The Google sentence also appears with "All of Google", which includes google.com.
- Did not run the formatter over whole files: the existing files do not match this version's formatting, so it would have changed unrelated lines.

### Links
- Branch `fix/steam-short-links-google`, code commit `4ed2f5f`.
- CI: https://github.com/danarrigo/grindset/actions/runs/51755198599 (passed)

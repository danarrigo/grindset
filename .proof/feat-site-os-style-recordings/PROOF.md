## ✅ Proof

**Verification level:** 2 Standard - a visible homepage section with new timed behaviour, across several files; no data, auth or release paths touched.

### Tasks
| Task | Result |
|---|---|
| Recordings play on a drawn Windows desktop (wallpaper, taskbar, windows) instead of a plain window | ✅ Done |
| New order: Set a rule, Earn minutes, Ask the AI, then from the start again | ✅ Done |
| Set a rule and Earn minutes play in a Grindset window on the desktop | ✅ Done |
| Ask the AI starts with the 1.72 s intro (Grindset minimizes, pointer clicks Discord, Discord opens), same steps and times as the mock | ✅ Done |
| The previous recording stays in the window while it minimizes, and Discord stays until the cover in front of it is solid (no bare wallpaper flash) | ✅ Done |
| The block covers the whole desktop, taskbar included, then at 14.55 s shrinks to a small window with Discord minimized in the taskbar | ✅ Done |
| The cover shrinks with no dark or light bands at its sides | ✅ Done |
| Around the recording, the cover takes the colour of the recording's own edge at that moment | ✅ Done |
| Taskbar clock follows the recording (9:40; 9:41 to 10:06; 10:06; 10:07) and shows the visitor's own date like 12/23/2026 | ✅ Done |
| Matches the mock's shots at 1440 and 390 px, dark and light | ✅ Done (two small notes under Decisions) |
| Follows the system theme: the mock's theme values became tokens in the page and its dark mode | ✅ Done |
| Everything on the desktop scales like a picture, with the mock's phone layout up to 560 px | ✅ Done |
| The sentence beside the heading now reads exactly as asked; no other text changed | ✅ Done |
| Pause sits to the right of the list and keeps its names; pausing or scrolling away during the intro stops it, and playing again restarts the intro; once the recording runs, its position is kept | ✅ Done |
| Picking an item always starts it from its beginning, also the current one and also while paused (for Ask the AI, with the intro) | ✅ Done |
| Lazy loading (800 px), playing only when 35% is visible, bar fill, muted, inline, preload, labels and hidden-video labels all kept | ✅ Done |
| Reduced motion: starts paused, no intro, picking Ask the AI shows the cover at once, nothing drawn moves or fades | ✅ Done |
| Screen readers get only the recordings, the list and the pause button; drawn parts are hidden and can't take focus | ✅ Done |
| Prerendered page has no date in its HTML and React logs no hydration warning | ✅ Done |
| No sideways scrolling at 320, 390, 768, 1366, 1440 and 1920 px | ✅ Done |
| The scene comes from a small piece of React state; only the bar fill and edge colour are written to elements each frame | ✅ Done |
| Existing pieces reused (Grindset mark, bar, window frame, shadows, easing, green, Discord and Spotify logos); unused CSS removed | ✅ Done |

### Tests
- Recordings load only when near, play in the new order, and loop back to Set a rule — ✅ passing
- Picking a recording and pausing/playing it — ✅ passing
- Ask the AI: before 1720 ms the recording neither plays nor shows; at 1720 ms it shows, plays and covers the desktop — ✅ passing
- The cover stays until 14.55 s and then becomes the small window — ✅ passing
- Pausing during the intro, and scrolling away during it, restarts the intro from its beginning — ✅ passing
- Once the recording runs, pause and play keep its position — ✅ passing
- Picking an item while paused plays it from its beginning — ✅ passing
- Reduced motion: nothing plays by itself, no intro, picking Ask the AI covers at once — ✅ passing
- Taskbar clock: 9:40, 9:41 at the start of Earn minutes, 10:06 from 20.5 s, 10:06 during the block, 10:07 after it; the date is the fixed test date — ✅ passing
- Picking Ask the AI again while the block is up keeps the recording's own edge colour around it (#111113 at its start) while the window minimizes, instead of clearing it — ✅ passing (it fails on the previous code)
- The server-rendered recordings contain no date — ✅ passing
- New tests added: the nine above after the first two (the first two were updated to the new order). As a sanity check, I broke the cover time and the lift time on purpose, and the matching tests failed. The edge-colour test fails on the code before the fix.
- Totals: 65 passed, 0 failed, 0 skipped

### UI changes
| Before | After |
|---|---|
| ![Set a rule, before, 1440 dark](https://github.com/danarrigo/grindset/blob/cf68bd67365fa6312e57ec6c4c1e48e6edb00729/.proof/feat-site-os-style-recordings/rules-before-desktop-dark.png?raw=true) | ![Set a rule, after, 1440 dark](https://github.com/danarrigo/grindset/blob/cf68bd67365fa6312e57ec6c4c1e48e6edb00729/.proof/feat-site-os-style-recordings/rules-after-desktop-dark.png?raw=true) |
| ![Set a rule, before, 1440 light](https://github.com/danarrigo/grindset/blob/cf68bd67365fa6312e57ec6c4c1e48e6edb00729/.proof/feat-site-os-style-recordings/rules-before-desktop-light.png?raw=true) | ![Set a rule, after, 1440 light](https://github.com/danarrigo/grindset/blob/cf68bd67365fa6312e57ec6c4c1e48e6edb00729/.proof/feat-site-os-style-recordings/rules-after-desktop-light.png?raw=true) |
| ![Set a rule, before, 390 dark](https://github.com/danarrigo/grindset/blob/cf68bd67365fa6312e57ec6c4c1e48e6edb00729/.proof/feat-site-os-style-recordings/rules-before-mobile-dark.png?raw=true) | ![Set a rule, after, 390 dark](https://github.com/danarrigo/grindset/blob/52174421e0edc69fd9d6b1c2f102fe368fd96589/.proof/feat-site-os-style-recordings/rules-after-mobile-dark.png?raw=true) |
| ![Set a rule, before, 390 light](https://github.com/danarrigo/grindset/blob/cf68bd67365fa6312e57ec6c4c1e48e6edb00729/.proof/feat-site-os-style-recordings/rules-before-mobile-light.png?raw=true) | ![Set a rule, after, 390 light](https://github.com/danarrigo/grindset/blob/52174421e0edc69fd9d6b1c2f102fe368fd96589/.proof/feat-site-os-style-recordings/rules-after-mobile-light.png?raw=true) |
| ![Ask the AI block, before, 1440 dark](https://github.com/danarrigo/grindset/blob/cf68bd67365fa6312e57ec6c4c1e48e6edb00729/.proof/feat-site-os-style-recordings/block-before-desktop-dark.png?raw=true) | ![Ask the AI block, after, 1440 dark](https://github.com/danarrigo/grindset/blob/cf68bd67365fa6312e57ec6c4c1e48e6edb00729/.proof/feat-site-os-style-recordings/block-after-desktop-dark.png?raw=true) |
| ![Ask the AI block, before, 1440 light](https://github.com/danarrigo/grindset/blob/cf68bd67365fa6312e57ec6c4c1e48e6edb00729/.proof/feat-site-os-style-recordings/block-before-desktop-light.png?raw=true) | ![Ask the AI block, after, 1440 light](https://github.com/danarrigo/grindset/blob/cf68bd67365fa6312e57ec6c4c1e48e6edb00729/.proof/feat-site-os-style-recordings/block-after-desktop-light.png?raw=true) |
| ![Ask the AI block, before, 390 dark](https://github.com/danarrigo/grindset/blob/cf68bd67365fa6312e57ec6c4c1e48e6edb00729/.proof/feat-site-os-style-recordings/block-before-mobile-dark.png?raw=true) | ![Ask the AI block, after, 390 dark](https://github.com/danarrigo/grindset/blob/cf68bd67365fa6312e57ec6c4c1e48e6edb00729/.proof/feat-site-os-style-recordings/block-after-mobile-dark.png?raw=true) |
| ![Ask the AI block, before, 390 light](https://github.com/danarrigo/grindset/blob/cf68bd67365fa6312e57ec6c4c1e48e6edb00729/.proof/feat-site-os-style-recordings/block-before-mobile-light.png?raw=true) | ![Ask the AI block, after, 390 light](https://github.com/danarrigo/grindset/blob/cf68bd67365fa6312e57ec6c4c1e48e6edb00729/.proof/feat-site-os-style-recordings/block-after-mobile-light.png?raw=true) |

- Set a rule: the recording now plays in a Grindset window on a wallpaper with a Windows taskbar; pause moved from the window's title bar to the right of the list; the list is in the new order. On phones the tray shows the arrow, Wi-Fi, volume, battery and clock, as in the mock (the two phone shots were retaken after that fix).
- Ask the AI: the block now covers the whole desktop, taskbar included, and fades into the cover with no visible seam.

After only, 1440 px dark:

| Discord open in the intro | The cover while it shrinks | The small window it leaves |
|---|---|---|
| ![Discord open](https://github.com/danarrigo/grindset/blob/cf68bd67365fa6312e57ec6c4c1e48e6edb00729/.proof/feat-site-os-style-recordings/discord-after-desktop-dark.png?raw=true) | ![Cover shrinking](https://github.com/danarrigo/grindset/blob/cf68bd67365fa6312e57ec6c4c1e48e6edb00729/.proof/feat-site-os-style-recordings/lift-after-desktop-dark.png?raw=true) | ![Small window](https://github.com/danarrigo/grindset/blob/cf68bd67365fa6312e57ec6c4c1e48e6edb00729/.proof/feat-site-os-style-recordings/small-after-desktop-dark.png?raw=true) |

Animation of the intro, the cover and the lift (animated WebP, 0.8 MB; recorded from the real page, with a jump cut between the start of the block and just before the lift):

![Intro, cover and lift](https://github.com/danarrigo/grindset/blob/cf68bd67365fa6312e57ec6c4c1e48e6edb00729/.proof/feat-site-os-style-recordings/takeover.webp?raw=true)

### Checks
| Check | Command | Result |
|---|---|---|
| Install | `npm ci` (in `site/`) | ✅ |
| Tests | `npm test` | ✅ 65 passed |
| Build | `npm run build` | ✅ page prerendered as static |
| Lint | Not needed (the site has no linter) | Not needed |
| Typecheck | `npx tsc --noEmit` | ✅ |
| Browser: real motion | Recorded the page from the end of Earn minutes through the intro, the cover, the lift and back to Set a rule; checked frames about every 50 ms | ✅ no flashes, jumps or side bands |
| Browser: matches the mock | Put my shots next to every shot in the mock's `shots` folder | ✅ |
| Browser: console | Production build at 1440 and 390, dark and light | ✅ no errors or warnings |
| Browser: hydration | Development server at all six widths | ✅ no hydration warning |
| Browser: sideways scroll | 320, 390, 768, 1366, 1440, 1920 px, dark and light | ✅ none |
| Browser: picking Ask the AI a second time | From the block and from the small window, at 1440 dark: the view's background logged on every frame, and screenshots about every 70 ms | ✅ sides stay dark (#111113) while the window minimizes; no light bars |
| Browser: phone tray | 390 px, dark and light, compared with the mock's 390 shot | ✅ arrow, Wi-Fi, volume, battery, clock; no Grindset mark; no sideways scroll |
| CI | `Verify and build`, website job on the final code commit | ✅ success |

### Files changed
- `site/components/app-recordings.tsx` — the recordings on a desktop: new order, the intro, the cover and the lift, the clock and date, all driven by a small scene state. The background around the recording follows the recording that is shown.
- `site/components/recordings-desktop.tsx` (new) — the purely drawn parts: taskbar, Discord window, window buttons and pointer. Only the parts hidden on phones carry the class that hides them.
- `site/app/home.css` — the desktop's styles from the mock with `recordings-` names, taskbar and wallpaper tokens for light and dark, the phone layout and reduced motion; the old window's styles removed.
- `site/app/page.tsx` — the one sentence beside the heading, wrapped like the text around it.
- `site/tests/homepage.test.tsx` — the two recordings tests updated to the new order, plus nine new ones, with fake timers and a fixed date.

### Check it yourself
1. Open the homepage and scroll to "This is the actual app."
2. You should see Set a rule in a Grindset window on a wallpaper, with a taskbar showing 9:40 AM and today's date. Then Earn minutes plays, with the clock running from 9:41 to 10:06.
3. Then the Grindset window minimizes, a pointer clicks Discord in the taskbar, Discord opens, and the block covers the whole desktop.
4. When the AI agrees, the block shrinks to a small window, the taskbar comes back with Discord in it, and the clock reads 10:07 AM.
5. Press pause during the Discord part, then play: the intro starts again from the beginning. Click any item while paused: it plays from its beginning.
6. Switch your system to light mode: the wallpaper and taskbar turn light.

### Not verified & risks
- The headless Chromium here can't play H.264, so all browser checks used a copy of the site outside the repo with the three recordings re-encoded as VP9 WebM under the same file names. The real MP4 files were not played in a browser here. The re-encode also causes tiny colour differences (one shade) in the cover, which do not come from the page.
- Only Chromium was checked; Safari and Firefox were not.
- The desktop text prefers Segoe UI, as the mock does. On Windows it will render in Segoe UI. Here it fell back to Inter, so the Windows look was not seen.
- Reduced motion was checked by unit tests only, not in a browser.
- The development server logs an "eval is not supported" warning because of the existing content security policy. It is development-only, comes from code this change doesn't touch, and the policy was out of scope.

### Decisions & assumptions
- The mock's shots show the taskbar clock a few pixels narrower than my page. When I ran the mock itself in the same browser, its clock was exactly as wide as mine (same font, size and features), so the gap most likely comes from the font the shots were taken with, not from the CSS. I kept the mock's CSS.
- The mock sets data attributes by hand. Here they are worked out from one small state (which recording, which step of the intro or block, which recording is visible, and a pick counter so picking the current item restarts it). The pointer's position is set on the pointer itself, not on the desktop.
- To decide whether playing again reruns the intro, the mock checks whether the recording is still at 0 s. I check whether the intro has finished. The two only differ if someone pauses within the first frame after the cover appears.
- The pause button sits inside the "App recordings" group, after the three items, as in the mock.
- The desktop reuses the existing window frame (shadow and edge highlight), with its edge drawn above the cover. The taskbar and wallpaper tokens keep the mock's names (`--task`, `--task-edge`, `--task-ink`, `--task-on`, `--task-dot`, `--wall`), next to the other tokens.
- The tray's Grindset mark is the shared mark itself, without the mock's extra wrapper. My first version left it showing on phones, which the mock does not: the rule that sizes the tray icons beat the rule that hides them. That is fixed. The phone tray now shows only the arrow, Wi-Fi, volume, battery and clock, and the hiding class is only on the parts it actually hides.

### Links
- Branch: `feat/site-os-style-recordings`
- Commit: `465e48d56ae22598f1b09576274c97061a17de99` (final code; first code commit `f416367d5fd1d208998ecd15e5e033b4f82b2fce`); screenshots in `cf68bd67365fa6312e57ec6c4c1e48e6edb00729` and, for the two retaken phone shots, `52174421e0edc69fd9d6b1c2f102fe368fd96589`
- PR: not opened (will be opened from the owner's account)
- CI: ✅ website job passed on the final code commit — https://github.com/danarrigo/grindset/actions/runs/51204599190/job/158155951017

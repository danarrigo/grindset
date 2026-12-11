## ✅ Proof

**Verification level:** 2 Standard - user-facing UI across several layouts, covered by golden tests; no logic changed.

### Tasks
| Task | Result |
|---|---|
| Wide windows (840px and up) get a two-column card, about 880px wide, with text and buttons on the left and the step content on the right | ✅ Done |
| Phone welcome page: preview and headline centered together as one block | ✅ Done |
| "What pulls you away?": 40px icons, 6 columns on desktop and 4 on phone, full-color unpicked apps, compact chips, fits without scrolling at 390x844 and 1280x800 | ✅ Done |
| Titles about 30px, permissions title shortened to "Let Grindset see apps" | ✅ Done |
| One accent (green) across progress bar, Skip for now, selection marks, chips, allowance and the main button | ✅ Done |
| No behavior change: same steps, callbacks, rules and test keys | ✅ Done |
| Phone golden regenerated, desktop golden tests added | ✅ Done |
| Before and after screenshots for every step at phone and desktop size | ✅ Done |
| Preview tooling removed from the branch | ✅ Done |

### Tests
- The four existing onboarding tests (first launch walkthrough, sign-in skips picking, groups cover apps, skipped for set-up users) — ✅ passing, unchanged
- New tests added: one test renders the welcome and groups pages at 1280x800 as goldens and checks the main button is a normal-size button, not the 54px full-width one
- Phone golden `mobile-onboarding-groups.png` regenerated with Flutter 3.47.9 on Linux
- Totals: 265 passed, 0 failed, 1 skipped (the skip was already there)

### UI changes
| Screen | Before | After |
|---|---|---|
| Phone - Welcome | ![before](before-phone-0.png) | ![after](after-phone-0.png) |
| Phone - What pulls you away | ![before](before-phone-1.png) | ![after](after-phone-1.png) |
| Phone - Permissions | ![before](before-phone-2.png) | ![after](after-phone-2.png) |
| Phone - Extras | ![before](before-phone-3.png) | ![after](after-phone-3.png) |
| Desktop - Welcome | ![before](before-desktop-0.png) | ![after](after-desktop-0.png) |
| Desktop - What pulls you away | ![before](before-desktop-1.png) | ![after](after-desktop-1.png) |
| Desktop - Permissions | ![before](before-desktop-2.png) | ![after](after-desktop-2.png) |
| Desktop - Extras | ![before](before-desktop-3.png) | ![after](after-desktop-3.png) |

Phone and desktop welcome, picking, permissions and extras pages were all rebuilt. Placeholder letters stand in for app icons because the preview has no installed apps.

### Checks
| Check | Command | Result |
|---|---|---|
| Build | not run (UI-only change, widget tests build the screens) | Not needed |
| Lint | `flutter analyze` | ✅ No issues |
| Typecheck | `flutter analyze` | ✅ No issues |
| Tests | `flutter test` | ✅ 265 passed |

### Files changed
- `lib/ui/onboarding.dart` — new wide card layout, centered phone welcome, denser smaller app grid, smaller titles, one green accent
- `test/widget_test.dart` — new desktop onboarding golden test
- `test/goldens/mobile-onboarding-groups.png` — regenerated for the new phone layout
- `test/goldens/desktop-onboarding-welcome.png`, `test/goldens/desktop-onboarding-groups.png` — new desktop goldens

### Check it yourself
1. Check out `feat/onboarding-redesign` and run the app on Windows with a fresh profile.
2. You should see one card with the headline and the dark focus preview side by side; every step keeps the card, with the green button on the left.
3. On the picking step, all 12 apps and the groups are visible without scrolling. Picked apps get a check.
4. Narrow the window under 840px to get the phone layout.

### Not verified & risks
- Not run on a real Windows machine or Android device; layouts were checked in Flutter test renders only.
- CI (`verify.yml`) was not run by me. Goldens were generated locally on Linux with Flutter 3.47.9, the CI version, but a font or rendering difference could still show up there.
- The permissions step was rendered with a fake tracker; real permission states (granted, pending) were not rendered.
- On very short windows the card shrinks and its columns scroll rather than clip.

### Decisions & assumptions
- Breakpoint is 840px wide, the same one `lib/app.dart` uses for its wide layout.
- The accent is the app's existing brand green, applied only inside onboarding with a local theme override, so the global theme is untouched.
- Phone keeps the full-width 54px button; only wide windows use normal-size buttons.
- The preview test hung on phone because the fake Android tracker's platform channels had no handler; stubbing them fixed it (tooling only, since removed).
- The right panel is a light gray tint so the two columns read apart.

### Links
- Branch: `feat/onboarding-redesign`
- Commit: see final message
- PR: not opened (will be opened from your account)
- CI: not run

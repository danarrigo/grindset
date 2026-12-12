## Proof

**Verification level:** 1 Small - styling of one onboarding widget plus a label fix, covered by golden tests.

### Tasks
| Task | Result |
|---|---|
| Welcome preview looks like a small Focus page (theme-aware, bold timer, green bar, "Focus session" + "ends 10:25 AM") | Done |
| Three preset apps shown as locked below it | Done |
| Fits the same space on phone and desktop, no overflow, no scrolling | Done |
| Full app names in the "What pulls you away?" grid (WhatsApp) | Done |
| No behavior change (steps, callbacks, keys, semantics; preview excluded from semantics) | Done |
| Regenerate goldens on Linux, Flutter 3.47.9 | Done |
| Before/after screenshots | Done |

### Tests
- Full suite on Flutter 3.47.9 (Linux), including onboarding tests and goldens: passing
- New tests added: none; existing onboarding goldens regenerated (desktop welcome, desktop groups). The phone groups golden did not change.
- Totals: 265 passed, 0 failed, 1 skipped

### UI changes
| Screen | Before | After |
|---|---|---|
| Welcome, phone, light | ![before](https://github.com/danarrigo/grindset/blob/26c775f/.proof/feat-onboarding-redesign/phone-light-welcome-before.png?raw=true) | ![after](https://github.com/danarrigo/grindset/blob/26c775f/.proof/feat-onboarding-redesign/phone-light-welcome-after.png?raw=true) |
| Welcome, desktop, light | ![before](https://github.com/danarrigo/grindset/blob/26c775f/.proof/feat-onboarding-redesign/desktop-light-welcome-before.png?raw=true) | ![after](https://github.com/danarrigo/grindset/blob/26c775f/.proof/feat-onboarding-redesign/desktop-light-welcome-after.png?raw=true) |
| Welcome, phone, dark | ![before](https://github.com/danarrigo/grindset/blob/26c775f/.proof/feat-onboarding-redesign/phone-dark-welcome-before.png?raw=true) | ![after](https://github.com/danarrigo/grindset/blob/26c775f/.proof/feat-onboarding-redesign/phone-dark-welcome-after.png?raw=true) |
| What pulls you away?, phone, light | ![before](https://github.com/danarrigo/grindset/blob/26c775f/.proof/feat-onboarding-redesign/phone-light-apps-before.png?raw=true) | ![after](https://github.com/danarrigo/grindset/blob/26c775f/.proof/feat-onboarding-redesign/phone-light-apps-after.png?raw=true) |
| What pulls you away?, desktop, light | ![before](https://github.com/danarrigo/grindset/blob/26c775f/.proof/feat-onboarding-redesign/desktop-light-apps-before.png?raw=true) | ![after](https://github.com/danarrigo/grindset/blob/26c775f/.proof/feat-onboarding-redesign/desktop-light-apps-after.png?raw=true) |

The preview is now a light or dark card following the app theme. It has the bold timer, green progress bar, Focus session line and three locked apps. WhatsApp shows in full on desktop; long names shrink slightly instead of being cut off.

### Checks
| Check | Command | Result |
|---|---|---|
| Lint/typecheck | `flutter analyze lib test` | passing, no issues |
| Tests | `flutter test` | passing |

### Files changed
- `lib/ui/onboarding.dart` - new preview look; app labels scale down instead of truncating
- `test/goldens/desktop-onboarding-welcome.png`, `test/goldens/desktop-onboarding-groups.png` - regenerated

### Check it yourself
1. Run the app with onboarding on, at phone and desktop size.
2. The welcome card should match the Focus page in light and dark; step two shows "WhatsApp" in full.

### Not verified & risks
- CI not run; no PR was opened per the brief.
- The "ends 10:25 AM" and "24:13" are fixed sample text, like the old "24:13".

### Decisions & assumptions
- Label fix uses scale-down text rather than changing the grid columns.
- Session line uses a wrapping row like the real Focus page, so it never overflows on narrow widths.
- Screenshots are referenced from commit 26c775f; this file was committed right after it, since a commit cannot contain its own SHA.

### Links
- Branch: `feat/onboarding-redesign`
- Commit: `80567b4`
- PR: #22 (existing)
- CI: not run

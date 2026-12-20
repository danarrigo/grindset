## Proof

**Verification level:** 1 Small - only test image files changed; no app or test code.

### Tasks
| Task | Result |
|---|---|
| Flutter 3.47.9 on Linux with the CI packages | Done |
| Run `flutter test` first and record failures | Done (4 tests failed, all on golden pixels) |
| Update goldens; only the 5 expected change | Done |
| Check each changed image differs only by the new text/label | Done |
| `flutter analyze` and full `flutter test` pass | Done |
| Commit and push to `feat/strict-mode-and-ux` | Done (no PR opened) |

### Tests
- Before the update: 4 tests failed, each only on a golden picture mismatch (rules and settings pictures share one test, study-switch is its own). Nothing else failed.
- After the update: all pass.
- Totals: 418 passed, 0 failed, 1 skipped (already skipped before)

### UI changes
| Before | After |
|---|---|
| Rules card (desktop): ![before](https://github.com/danarrigo/grindset/blob/85a01fb40aaf5807d9f36bfd3ccd9d1308652d71/.proof/feat/strict-mode-and-ux/desktop-rules-before.png?raw=true) | ![after](https://github.com/danarrigo/grindset/blob/85a01fb40aaf5807d9f36bfd3ccd9d1308652d71/.proof/feat/strict-mode-and-ux/desktop-rules-after.png?raw=true) |
| Settings strict mode (desktop): ![before](https://github.com/danarrigo/grindset/blob/85a01fb40aaf5807d9f36bfd3ccd9d1308652d71/.proof/feat/strict-mode-and-ux/desktop-settings-before.png?raw=true) | ![after](https://github.com/danarrigo/grindset/blob/85a01fb40aaf5807d9f36bfd3ccd9d1308652d71/.proof/feat/strict-mode-and-ux/desktop-settings-after.png?raw=true) |
| Onboarding groups (desktop): ![before](https://github.com/danarrigo/grindset/blob/85a01fb40aaf5807d9f36bfd3ccd9d1308652d71/.proof/feat/strict-mode-and-ux/desktop-onboarding-groups-before.png?raw=true) | ![after](https://github.com/danarrigo/grindset/blob/85a01fb40aaf5807d9f36bfd3ccd9d1308652d71/.proof/feat/strict-mode-and-ux/desktop-onboarding-groups-after.png?raw=true) |
| Onboarding groups (mobile): ![before](https://github.com/danarrigo/grindset/blob/85a01fb40aaf5807d9f36bfd3ccd9d1308652d71/.proof/feat/strict-mode-and-ux/mobile-onboarding-groups-before.png?raw=true) | ![after](https://github.com/danarrigo/grindset/blob/85a01fb40aaf5807d9f36bfd3ccd9d1308652d71/.proof/feat/strict-mode-and-ux/mobile-onboarding-groups-after.png?raw=true) |
| Settings, study switch (top edge): ![before](https://github.com/danarrigo/grindset/blob/85a01fb40aaf5807d9f36bfd3ccd9d1308652d71/.proof/feat/strict-mode-and-ux/settings-study-switch-before.png?raw=true) | ![after](https://github.com/danarrigo/grindset/blob/85a01fb40aaf5807d9f36bfd3ccd9d1308652d71/.proof/feat/strict-mode-and-ux/settings-study-switch-after.png?raw=true) |

What changed on screen: rule card now reads "30 min left today" only; onboarding app icons covered by the picked group show "in Social media"; Settings strict mode text is the new shorter sentence. Because the strict mode text is shorter, content below it sits slightly higher; the onboarding grid is taller where labels were added, pushing content down. No other visual change.

### Checks
| Check | Command | Result |
|---|---|---|
| Static analysis | `flutter analyze` | No issues |
| Full test suite | `flutter test` | Pass (418 passed, 1 skipped) |
| Only expected goldens changed | `git status` after `--update-goldens` | Exactly the 5 listed files |

### Files changed
- `test/goldens/desktop-rules.png`, `desktop-settings.png`, `desktop-onboarding-groups.png`, `mobile-onboarding-groups.png`, `settings-study-switch.png` - regenerated on Linux for the new copy.

### Check it yourself
1. Check out `feat/strict-mode-and-ux`, use Flutter 3.47.9 on Linux.
2. Run `flutter pub get`, `flutter analyze`, `flutter test`; all should pass.

### Not verified & risks
- CI on GitHub was not run by me; local run only.
- Goldens are Linux-rendered, so they will fail on Windows/macOS (same as before).

### Decisions & assumptions
- Included `settings-study-switch.png` per the task's answer; its only difference is the top-edge strict mode text.

### Links
- Branch: `feat/strict-mode-and-ux`; golden commit `f6fca54`; proof images commit `85a01fb`

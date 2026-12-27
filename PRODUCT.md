# Product

<!-- impeccable:product-schema 1 -->

## Platform

web

The app itself is Flutter (Windows, Android) plus a browser extension. This record covers the public website at grindset.now in `site/`.

## Stack

Website: Next.js (React, TypeScript) with Tailwind, npm, deployed on Vercel through its GitHub integration (root directory `site/`). Tests use Vitest. Cloudflare Web Analytics, cookieless.

## Users

Anyone who wants to spend less time on distracting apps and sites, on a Windows PC and in the browser. The audience is deliberately broad, not one niche.

## Product Purpose

Grindset is a free, local-first focus and activity tracker and blocker. People set daily budgets for distracting apps and sites, schedule focus hours, run focus timers and see their recorded usage. The website's job is to make a first-time visitor understand that, trust it, and download it.

## Positioning

No single feature is unique, so the claim is the combination: there is no override button; opening a blocked app or site anyway means explaining why, and an AI judges whether the reason is real (an urge is refused, a genuine need gets a few minutes). Earned time backs it up (five focused minutes earn one minute in blocked apps), and rules, budgets and usage sync across Windows and the browser. Lead with the AI unlock check: you can't talk your way out of focus.

## Operating Context

- Windows app: tracks the foreground app and covers a restricted app with an explanation screen. The installer is unsigned, so Windows SmartScreen warns on first run ("More info → Run anyway").
- Browser extension for Chrome, Edge and Firefox-based browsers (Firefox, Zen), listed on addons.mozilla.org; pairs with the local Windows app.
- Android exists but is not promoted yet: the site says "coming soon".
- Cloud sign-in is optional; local timers, rules and usage work without an account. The AI unlock check needs sign-in and has a daily limit.
- Installed apps depend on site URLs: `/confirmed/`, `/reset-password/`, `/latest.json`; the extension uses `/firefox/updates.json`. These must keep working.

## Capabilities and Constraints

- Free. No pricing page, no promise of "free forever", no mention of a future paid tier.
- Never collects window titles, screenshots or keystrokes. No ads.
- Not a tamper-proof lock: you can still quit Grindset on purpose; restrictions work only while the app and tracking run.
- Site pages: home, privacy, reset password, email confirmed, delete account.
- Undecided: a future paid tier (sync + AI) is possible but must not appear on the site.

## Brand Commitments

- Name: Grindset (formerly Lockin). Domain grindset.now. Existing tagline: "Make room for focus."
- Voice: plain, short, honest about limits; no hype.
- Existing icon: `site/icon.svg`. App font: Inter.

## Evidence on Hand

- Real app screens rendered by widget tests in `test/goldens/` (desktop and mobile, light and dark: focus, rules, settings, onboarding, break, breathing).
- No testimonials, user counts, reviews or press exist. Do not invent any.
- No recording of the AI unlock check yet.

## Product Principles

1. Prove with the real app, never claim with stock imagery or invented numbers.
2. Honest about limits: say what Grindset does not do.
3. Privacy is a feature, stated plainly.
4. Friction where it helps focus, none where it doesn't (downloading must be one click).

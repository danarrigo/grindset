import Image from "next/image";
import { ArrowIcon, DownloadButton, SiteFooter, SiteHeader } from "@/components/chrome";
import { FocusTimer } from "@/components/focus-timer";
import { UnlockExchange } from "@/components/unlock-exchange";
import { firefoxAddon, releasesPage } from "@/lib/release";
import rules from "@/public/screens/desktop-rules.png";
import settings from "@/public/screens/desktop-settings.png";

const faq = [
  {
    q: "Is it really free?",
    a: "Yes. Download it and use everything, with or without an account.",
  },
  {
    q: "Why does Windows say it protected my PC?",
    a: "The installer isn't code-signed yet, so Windows SmartScreen warns about it on first run. Choose More info, then Run anyway. Only do this with the installer from this site or the official releases page.",
  },
  {
    q: "Can't I just quit Grindset?",
    a: "You can. Grindset is not a tamper-proof lock, and blocking works only while the app and tracking run. It's built to stop the reflex, not to fight you.",
  },
  {
    q: "Do I need an account?",
    a: "No. Timers, rules and usage work on your device without one. An account adds sync between devices and the AI unlock check.",
  },
  {
    q: "What does the AI see?",
    a: "Only when you ask to unlock: your reason, the app or site's name, why it's blocked, your local time and how many times you unlocked today. Never your email, activity or rules. Reasons aren't stored.",
  },
  {
    q: "What about Android and Mac?",
    a: "Android is coming soon. There's no Mac version yet.",
  },
];

export default function Home() {
  return (
    <>
      <SiteHeader />
      <main>
        <section className="mx-auto max-w-[1240px] px-5 pt-2 sm:px-8 sm:pt-4">
          <FocusTimer />
          <div className="grid items-start gap-12 pb-24 pt-10 sm:pt-12 lg:grid-cols-[1.15fr_1fr] lg:gap-20">
            <div>
              <h1 className="max-w-[12ch] text-[clamp(38px,5.6vw,72px)] font-bold leading-[0.98] tracking-[-0.04em]">
                You can’t talk your way out of focus.
              </h1>
              <p className="mt-5 max-w-[34em] text-[18px] leading-[1.55] text-muted sm:text-[20px]">
                Grindset blocks the apps and sites that eat your day. There’s no override button. To loosen a block you explain
                why, and an AI decides if it’s a real need or just an urge.
              </p>
              <div className="mt-7 flex flex-wrap items-center gap-x-6 gap-y-4">
                <DownloadButton large />
                <a href={firefoxAddon} className="inline-flex items-center gap-1.5 text-[16px] font-semibold text-go no-underline hover:underline">
                  Firefox extension <ArrowIcon />
                </a>
              </div>
              <p className="mt-4 text-[14px] text-faint">Free · Windows 10 and 11 · Android coming soon</p>
            </div>
            <UnlockExchange />
          </div>
        </section>

        <section id="how" className="border-t border-line">
          <div className="mx-auto max-w-[1240px] px-5 py-24 sm:px-8 sm:py-32">
            <h2 className="max-w-[16ch] text-[clamp(34px,4.6vw,56px)] font-bold leading-[1.02] tracking-[-0.035em]">
              Decide once. Then stop deciding.
            </h2>
            <div className="mt-16 grid items-center gap-12 lg:grid-cols-[1fr_1.35fr] lg:gap-20">
              <div className="max-w-[30em]">
                <h3 className="text-[24px] font-semibold tracking-[-0.02em]">Set the rules while you’re calm</h3>
                <p className="mt-3 text-[18px] leading-[1.6] text-muted">
                  Give distracting apps and sites a daily budget, block them while you focus, or schedule focus hours that run by
                  themselves. Pick from suggestions or choose <span className="text-ink">All social media</span> for one shared
                  budget across 17 services.
                </p>
              </div>
              <Shot src={rules} alt="Grindset's Rules screen on Windows, with Discord blocked while you focus and 30 minutes left today." />
            </div>
            <div className="mt-24 grid items-center gap-12 lg:grid-cols-[1.35fr_1fr] lg:gap-20">
              <Shot
                src={settings}
                alt="Grindset's Settings on Windows, showing Strict mode and Earned time turned on: every 5 focused minutes earn 1 minute."
                className="lg:order-first"
              />
              <div className="max-w-[30em]">
                <h3 className="text-[24px] font-semibold tracking-[-0.02em]">Earn your scroll time</h3>
                <p className="mt-3 text-[18px] leading-[1.6] text-muted">
                  With earned time on, blocked apps open only on minutes you earn by focusing. Every 5 focused minutes earn 1. The
                  balance resets at midnight, and your minutes left show in the tray and on the extension’s badge.
                </p>
              </div>
            </div>
            <div className="mt-24 grid gap-x-20 gap-y-10 border-t border-line pt-16 md:grid-cols-3">
              <Fact title="No override">A block lasts until its session, schedule or day ends. The only way through is a reason the AI accepts.</Fact>
              <Fact title="Windows and your browser">The Windows app covers blocked apps; the extension blocks sites in Firefox, Zen, Chrome and Edge.</Fact>
              <Fact title="Synced if you want">Sign in to share rules, budgets and usage across devices. Without an account, nothing leaves your PC.</Fact>
            </div>
          </div>
        </section>

        <section id="privacy" className="bg-panel">
          <div className="mx-auto grid max-w-[1240px] gap-12 px-5 py-24 sm:px-8 sm:py-28 lg:grid-cols-[1fr_1.2fr] lg:gap-20">
            <h2 className="max-w-[14ch] text-[clamp(34px,4.6vw,56px)] font-bold leading-[1.02] tracking-[-0.035em]">
              It tracks time, not you.
            </h2>
            <ul className="divide-y divide-line text-[18px] leading-[1.55]">
              {[
                ["Names and times only", "Grindset records which app or website was in front, and for how long. Never screen contents, keystrokes, page titles or full web addresses."],
                ["Local first", "Everything stays on your device unless you sign in to sync."],
                ["No ads, never sold", "Your data isn’t sold or shared for advertising."],
              ].map(([t, d]) => (
                <li key={t} className="py-5 first:pt-0">
                  <span className="font-semibold">{t}.</span> <span className="text-muted">{d}</span>
                </li>
              ))}
              <li className="py-5 text-[16px]">
                <a href="/privacy/" className="font-semibold text-go">Read the privacy policy</a>
              </li>
            </ul>
          </div>
        </section>

        <section id="faq" className="mx-auto max-w-[1240px] px-5 py-24 sm:px-8 sm:py-32">
          <h2 className="text-[clamp(34px,4.6vw,56px)] font-bold leading-[1.02] tracking-[-0.035em]">Questions</h2>
          <div className="mt-12 grid gap-x-20 md:grid-cols-2">
            {faq.map((f) => (
              <details key={f.q} className="group border-t border-line py-5">
                <summary className="flex cursor-pointer list-none items-center justify-between gap-6 text-[19px] font-semibold tracking-[-0.01em] [&::-webkit-details-marker]:hidden">
                  {f.q}
                  <svg className="shrink-0 text-faint transition-transform duration-200 group-open:rotate-45" width="18" height="18" viewBox="0 0 20 20" aria-hidden="true">
                    <path d="M10 4v12M4 10h12" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" />
                  </svg>
                </summary>
                <p className="mt-3 max-w-[38em] text-[17px] leading-[1.6] text-muted">{f.a}</p>
              </details>
            ))}
          </div>
        </section>

        <section id="download" className="border-t border-line">
          <div className="mx-auto max-w-[1240px] px-5 py-24 sm:px-8 sm:py-32">
            <h2 className="max-w-[14ch] text-[clamp(40px,6vw,80px)] font-bold leading-[0.98] tracking-[-0.045em]">
              Start your first session.
            </h2>
            <div className="mt-12 grid gap-12 lg:grid-cols-[auto_1fr] lg:items-start lg:gap-20">
              <div>
                <DownloadButton large />
                <p className="mt-4 text-[14px] text-faint">Free · Windows 10 and 11 (64-bit)</p>
              </div>
              <ol className="grid max-w-[44em] gap-4 text-[17px] leading-[1.55] text-muted sm:grid-cols-3 sm:gap-8">
                <li>
                  <span className="block font-semibold text-ink">If Windows warns you</span>
                  The installer isn’t signed yet. Choose <span className="text-ink">More info</span>, then{" "}
                  <span className="text-ink">Run anyway</span>.
                </li>
                <li>
                  <span className="block font-semibold text-ink">Add the extension</span>
                  <a href={firefoxAddon} className="text-go">Firefox and Zen</a> from Mozilla. Chrome and Edge load it from the{" "}
                  <a href={releasesPage} className="text-go">release files</a>.
                </li>
                <li>
                  <span className="block font-semibold text-ink">Android</span>
                  Coming soon.
                </li>
              </ol>
            </div>
          </div>
        </section>
      </main>
      <SiteFooter />
    </>
  );
}

function Shot({ src, alt, className = "" }: { src: typeof rules; alt: string; className?: string }) {
  return (
    <Image
      src={src}
      alt={alt}
      sizes="(min-width: 1024px) 680px, 100vw"
      className={`h-auto w-full rounded-[18px] border border-line shadow-[0_2px_4px_rgb(0_0_0/0.04),0_30px_60px_-30px_rgb(0_0_0/0.3)] ${className}`}
    />
  );
}

function Fact({ title, children }: { title: string; children: React.ReactNode }) {
  return (
    <div>
      <h3 className="text-[19px] font-semibold tracking-[-0.01em]">{title}</h3>
      <p className="mt-2 text-[17px] leading-[1.6] text-muted">{children}</p>
    </div>
  );
}

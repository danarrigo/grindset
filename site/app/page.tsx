import type { Viewport } from "next";
import Link from "next/link";
import "./home.css";
import { AppRecordings } from "@/components/app-recordings";
import { BudgetWall } from "@/components/budget-wall";
import { ChevronIcon, DownloadButton, Logo, SiteFooter } from "@/components/chrome";
import { Clock } from "@/components/clock";
import { ClockStage } from "@/components/clock-stage";
import { DemoAppProvider } from "@/components/demo-app";
import { DesktopScene } from "@/components/desktop-scene";
import { DownloadPill } from "@/components/download-pill";
import { FaqAccordion, type FaqItem } from "@/components/faq-accordion";
import { FocusTimer } from "@/components/focus-timer";
import { Tally } from "@/components/tally";
import { firefoxAddon } from "@/lib/release";

export const viewport: Viewport = {
  themeColor: [
    { media: "(prefers-color-scheme: light)", color: "#eceeec" },
    { media: "(prefers-color-scheme: dark)", color: "#000000" },
  ],
};

const faq: readonly FaqItem[] = [
  {
    q: "Is it really free?",
    a: "Yes. Download it and use everything, with or without an account.",
  },
  {
    q: "Why does Windows say it protected my PC?",
    a: "The installer isn’t code-signed yet, so Windows SmartScreen warns about it on first run. Choose More info, then Run anyway. Only do this with the installer from this site or the official releases page.",
  },
  {
    q: "Can’t I just quit Grindset?",
    a: "You can. Grindset is not a tamper-proof lock, and blocking works only while the app and tracking run. It’s built to stop the reflex, not to fight you.",
  },
  {
    q: "Do I need an account?",
    a: "No. Timers, rules and usage work on your device without one. An account adds sync between devices and the AI unlock check.",
  },
  {
    q: "What does the AI see?",
    a: "Only when you ask to unlock: your reason, the app or site’s name, why it’s blocked, your local time and how many times you unlocked today. Never your email, activity or rules. Reasons aren’t stored on our server.",
  },
  {
    q: "What about Android and Mac?",
    a: "Android is coming soon. There’s no Mac version yet.",
  },
];

const privacyPillars = [
  {
    title: "Names and times only",
    body: "Which app or website was in front, and for how long. Never screen contents, keystrokes, page titles or full web addresses.",
  },
  {
    title: "Local first",
    body: "Timers, rules and usage stay on your device unless you sign in to sync.",
  },
  {
    title: "No ads, honest limits",
    body: "Your data isn’t sold or shared for advertising. Grindset stops the reflex, not a deliberate quit.",
  },
] as const;

export default function Home() {
  return (
    <DemoAppProvider>
      <div className="home">
        <main>
          <ClockStage>
            <section className="hero">
              <div className="wrap hero-inner">
                <div className="hero-fade w-max">
                  <Logo />
                </div>
                <div className="hero-body">
                  <FocusTimer />
                  <div className="hero-copy hero-fade">
                    <h1 className="display">
                      <span>You can’t talk your</span> <span>way out of focus.</span>
                    </h1>
                    <div>
                      <p className="lede">
                        Grindset blocks the apps and sites that eat your day. To open one anyway, you explain why, and an
                        AI decides if it’s a real need or just an urge.
                      </p>
                      <div className="hero-actions">
                        <DownloadButton large />
                        <a href={firefoxAddon} className="quiet-link">
                          Firefox extension
                          <ChevronIcon />
                        </a>
                      </div>
                      <p className="fine">Free · Windows 10 and 11 · Android coming soon</p>
                    </div>
                  </div>
                </div>
              </div>
            </section>
            <DesktopScene />
          </ClockStage>

          <section className="home-section">
            <div className="wrap">
              <div className="split">
                <h2 className="display max-w-[9ch]">Earn your scroll time.</h2>
                <p className="lede">Every 5 focused minutes earn 1 in your blocked apps. It resets at midnight.</p>
              </div>
              <Tally />
            </div>
          </section>

          <section className="home-section">
            <div className="wrap rules-grid">
              <div>
                <h2 className="display rules-title">Set rules while you’re calm.</h2>
                <p className="lede mt-[22px]">
                  Daily budgets, focus blocks and Lock hours. Or one shared budget for all 21 social media services.
                </p>
              </div>
              <BudgetWall />
            </div>
          </section>

          <section className="home-section">
            <div className="wrap">
              <div className="split">
                <h2 className="display max-w-[9ch]">This is the actual app.</h2>
                <p className="lede">
                  Real recordings of Grindset. Only the desktop around them is drawn, and the AI’s replies are examples.
                </p>
              </div>
              <AppRecordings />
            </div>
          </section>

          <section id="privacy" className="home-section">
            <div className="wrap">
              <h2 className="display mx-auto max-w-[16ch] text-center">It tracks time, not you.</h2>
              <div className="mt-16 grid gap-x-12 gap-y-12 sm:mt-20 md:grid-cols-3">
                {privacyPillars.map((pillar) => (
                  <div key={pillar.title}>
                    <h3 className="text-[24px] font-semibold tracking-[-0.025em] text-ink">{pillar.title}</h3>
                    <p className="mt-3 text-[17px] leading-[1.6] text-muted">{pillar.body}</p>
                  </div>
                ))}
              </div>
              <p className="mt-14 text-center">
                <Link href="/privacy/" className="quiet-link">
                  Read the privacy policy
                  <ChevronIcon />
                </Link>
              </p>
            </div>
          </section>

          <section id="faq" className="home-section">
            <div className="mx-auto max-w-[820px] px-5 sm:px-8">
              <h2 className="display text-center">Questions</h2>
              <FaqAccordion items={faq} />
            </div>
          </section>

          <section id="download" data-light-end="" className="download-section">
            <div aria-hidden="true" className="light-host" />
            <div className="wrap download-inner">
              <Clock slot="end" text="25:00" done={0} />
              <div className="hero-copy">
                <h2 className="display max-w-[9ch]">Start your first session.</h2>
                <div>
                  <DownloadButton large />
                  <p className="fine">Free · Windows 10 and 11 (64-bit)</p>
                  <p className="fine">
                    The installer isn’t signed yet. If Windows warns you, choose <strong>More info</strong>, then{" "}
                    <strong>Run anyway</strong>. Android is coming soon.
                  </p>
                </div>
              </div>
            </div>
          </section>
        </main>
        <SiteFooter />
        <DownloadPill />
      </div>
    </DemoAppProvider>
  );
}

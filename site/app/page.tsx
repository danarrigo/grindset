import Link from "next/link";
import { AppVideo } from "@/components/app-video";
import { ChevronIcon, DownloadButton, Logo, SiteFooter } from "@/components/chrome";
import { DesktopScene } from "@/components/desktop-scene";
import { FaqAccordion, type FaqItem } from "@/components/faq-accordion";
import { FocusTimer } from "@/components/focus-timer";
import { firefoxAddon, releasesPage } from "@/lib/release";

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
    a: "Only when you ask to unlock: your reason, the app or site’s name, why it’s blocked, your local time and how many times you unlocked today. Never your email, activity or rules. Reasons aren’t stored.",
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

function Chapter({
  id,
  tone,
  flip = false,
  title,
  lede,
  after,
  children,
}: {
  id?: string;
  tone: "ground" | "band" | "night";
  flip?: boolean;
  title: string;
  lede: React.ReactNode;
  after?: React.ReactNode;
  children: React.ReactNode;
}) {
  const night = tone === "night";
  return (
    <section
      id={id}
      className={`relative overflow-hidden ${night ? "chapter-night" : tone === "band" ? "bg-band" : "bg-ground"}`}
    >
      <div
        className={`chapter-pad mx-auto grid max-w-[1240px] items-center gap-12 px-5 sm:px-8 lg:gap-16 ${
          flip ? "lg:grid-cols-[7fr_5fr]" : "lg:grid-cols-[5fr_7fr]"
        }`}
      >
        <div className={flip ? "lg:order-2" : ""}>
          <h2
            className={`chapter-title max-w-[13ch] font-bold leading-[0.98] tracking-[-0.04em] ${
              night ? "text-[#f5f5f7]" : "text-ink"
            }`}
          >
            {title}
          </h2>
          <p
            className={`mt-5 max-w-[34ch] text-[18px] leading-[1.5] sm:text-[20px] ${
              night ? "text-[#a1a1a6]" : "text-muted"
            }`}
          >
            {lede}
          </p>
          {after}
        </div>
        <div className="relative">
          {night && <div aria-hidden="true" className="ai-beam" />}
          <div className="relative z-10">{children}</div>
        </div>
      </div>
    </section>
  );
}

export default function Home() {
  return (
    <>
      <main>
        <section className="hero-stage relative overflow-hidden bg-ground">
          <div className="hero-pad relative mx-auto flex min-h-svh max-w-[1240px] flex-col px-5 sm:px-8">
            <div>
              <Logo />
            </div>
            <div className="my-auto pt-[clamp(20px,4svh,48px)]">
              <FocusTimer />
              <div className="mt-[clamp(28px,5svh,64px)] grid items-end gap-8 lg:grid-cols-[1.1fr_1fr] lg:gap-16">
                <h1 className="hero-title max-w-[13ch] font-bold leading-[0.96] tracking-[-0.04em] text-ink">
                  You can’t talk your way out of focus.
                </h1>
                <div className="lg:pb-1">
                  <p className="max-w-[34em] text-[17px] leading-[1.5] text-muted sm:text-[19px]">
                    Grindset blocks the apps and sites that eat your day. To loosen a block you explain why, and an
                    AI decides if it’s a real need or just an urge.
                  </p>
                  <div className="mt-[clamp(18px,3svh,28px)] flex flex-wrap items-center gap-x-6 gap-y-3">
                    <DownloadButton large />
                    <a
                      href={firefoxAddon}
                      className="inline-flex items-center gap-1 text-[16px] font-semibold text-go no-underline hover:underline"
                    >
                      Firefox extension
                      <ChevronIcon />
                    </a>
                  </div>
                  <p className="mt-4 text-[14px] text-faint">Free · Windows 10 and 11 · Android coming soon</p>
                </div>
              </div>
            </div>
          </div>
        </section>

        <section id="try" className="scene-section relative bg-ground">
          <div className="mx-auto max-w-[1240px] px-5 pb-[clamp(64px,12svh,140px)] pt-[clamp(40px,8svh,96px)] sm:px-8">
            <div className="mx-auto mb-[clamp(24px,4svh,44px)] max-w-[44rem] text-center">
              <h2 className="chapter-title font-bold leading-[0.98] tracking-[-0.04em] text-ink">
                Go on, try to open YouTube.
              </h2>
              <p className="mx-auto mt-4 max-w-[46ch] text-[17px] leading-[1.5] text-muted sm:text-[19px]">
                This is Grindset mid-session. Click the tabs, flip the rules, and ask the AI for a few minutes.
              </p>
            </div>
            <div className="scene-fit mx-auto">
              <DesktopScene />
            </div>
            <p className="mt-6 text-center text-[14px] text-faint">
              Websites are blocked by the{" "}
              <a href={firefoxAddon} className="font-medium text-go no-underline hover:underline">
                Firefox and Zen add-on
              </a>{" "}
              or the{" "}
              <a href={releasesPage} className="font-medium text-go no-underline hover:underline">
                Chrome, Edge, Brave and Opera extension
              </a>
              , paired with the Windows app.
            </p>
          </div>
        </section>

        <Chapter
          id="ai-gate"
          tone="night"
          title="No override button."
          lede="Hit a block and you have to make your case. Urges stay shut. Real work gets just enough minutes."
        >
          <AppVideo name="unlock" width={1240} height={1000} label="Recording of Grindset: asking the AI to open Discord during a focus session, first refused, then allowed for a team call" />
          <p className="mt-4 text-center text-[13px] text-[#a1a1a6]">Recorded in the app. The AI’s replies are examples.</p>
        </Chapter>

        <Chapter
          tone="ground"
          flip
          title="Earn your scroll time."
          lede="Every 5 focused minutes earn 1 in your blocked apps. It resets at midnight."
        >
          <AppVideo name="earned" width={1720} height={1120} label="Recording of Grindset: a 25 minute focus session, sped up, earning 5 minutes for blocked apps" />
        </Chapter>

        <Chapter
          tone="band"
          title="Set rules while you’re calm."
          lede={
            <>
              Daily budgets, focus blocks and Lock hours. Or one shared budget for all 21 social media services.
            </>
          }
        >
          <AppVideo name="rules" width={1720} height={1120} label="Recording of Grindset: adding one shared daily limit for social media" />
        </Chapter>

        <section id="privacy" className="bg-band">
          <div className="mx-auto max-w-[1240px] px-5 py-24 sm:px-8 sm:py-36">
            <h2 className="mx-auto max-w-[16ch] text-center text-[clamp(40px,6.4vw,88px)] font-bold leading-[0.98] tracking-[-0.04em] text-ink">
              It tracks time, not you.
            </h2>
            <div className="mt-16 grid gap-x-12 gap-y-12 sm:mt-20 md:grid-cols-3">
              {privacyPillars.map((pillar) => (
                <div key={pillar.title}>
                  <h3 className="text-[24px] font-bold tracking-[-0.025em] text-ink">{pillar.title}</h3>
                  <p className="mt-3 text-[17px] leading-[1.6] text-muted">{pillar.body}</p>
                </div>
              ))}
            </div>
            <div className="mt-14 text-center">
              <Link
                href="/privacy/"
                className="inline-flex items-center gap-1 text-[16px] font-semibold text-go no-underline hover:underline"
              >
                Read the privacy policy
                <ChevronIcon />
              </Link>
            </div>
          </div>
        </section>

        <section id="faq" className="bg-ground">
          <div className="mx-auto max-w-[820px] px-5 py-24 sm:px-8 sm:py-36">
            <h2 className="text-center text-[clamp(40px,5.6vw,72px)] font-bold leading-[1] tracking-[-0.04em] text-ink">
              Questions
            </h2>
            <FaqAccordion items={faq} />
          </div>
        </section>

        <section id="download" className="bg-band">
          <div className="mx-auto max-w-[1240px] px-5 py-[clamp(80px,14svh,160px)] text-center sm:px-8">
            <div aria-hidden="true" className="app-icon-3d mx-auto mb-12">
              <svg viewBox="0 0 32 32" className="size-full">
                <g fill="#fff">
                  <rect x="8" y="7" width="16" height="4" />
                  <rect x="8" y="7" width="4" height="18" />
                  <rect x="8" y="21" width="16" height="4" />
                  <rect x="20" y="15" width="4" height="10" />
                </g>
                <rect x="15" y="15" width="9" height="4" fill="#30d158" />
              </svg>
            </div>
            <h2 className="mx-auto max-w-[12ch] text-[clamp(48px,8vw,96px)] font-bold leading-[0.96] tracking-[-0.04em] text-ink">
              Start your first session.
            </h2>
            <div className="mt-12 flex justify-center">
              <DownloadButton large />
            </div>
            <p className="mt-5 text-[15px] text-faint">Free · Windows 10 and 11 (64-bit)</p>
            <p className="mx-auto mt-10 max-w-[52ch] text-[15px] leading-[1.6] text-muted">
              The installer isn’t signed yet. If Windows warns you, choose{" "}
              <span className="font-medium text-ink">More info</span>, then{" "}
              <span className="font-medium text-ink">Run anyway</span>. Android is coming soon.
            </p>
          </div>
        </section>
      </main>
      <SiteFooter />
    </>
  );
}

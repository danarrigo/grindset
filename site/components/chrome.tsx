import Link from "next/link";

export function Logo() {
  return (
    <Link href="/" className="flex items-center gap-2.5 text-[19px] font-semibold tracking-[-0.01em] text-ink no-underline">
      <svg width="28" height="28" viewBox="0 0 32 32" aria-hidden="true">
        <rect width="32" height="32" rx="7.2" fill="#1c1c1e" />
        <g fill="#fff"><rect x="8" y="7" width="16" height="4" /><rect x="8" y="7" width="4" height="18" /><rect x="8" y="21" width="16" height="4" /><rect x="20" y="15" width="4" height="10" /></g>
        <rect x="15" y="15" width="9" height="4" fill="#30d158" />
      </svg>
      Grindset
    </Link>
  );
}

export function DownloadIcon({ className = "" }: { className?: string }) {
  return (
    <svg className={className} width="18" height="18" viewBox="0 0 20 20" fill="none" aria-hidden="true">
      <path d="M10 3v9.5m0 0 4-4m-4 4-4-4M4 16.5h12" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" />
    </svg>
  );
}

export function ArrowIcon() {
  return (
    <svg width="16" height="16" viewBox="0 0 20 20" fill="none" aria-hidden="true">
      <path d="M4 10h11m0 0-4.5-4.5M15 10l-4.5 4.5" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" />
    </svg>
  );
}

export const downloadHref = "/download/windows/";

export function DownloadButton({ large = false }: { large?: boolean }) {
  return (
    <a
      href={downloadHref}
      className={`inline-flex items-center gap-2.5 rounded-xl bg-go font-semibold text-on-go no-underline shadow-[0_1px_2px_rgb(0_0_0/0.12),0_6px_16px_-6px_color-mix(in_srgb,var(--go)_60%,transparent)] transition-[transform,filter] duration-200 ease-out hover:brightness-110 active:translate-y-px ${
        large ? "px-7 py-[18px] text-[18px]" : "px-[18px] py-[11px] text-[15px]"
      }`}
    >
      <DownloadIcon />
      Download for Windows
    </a>
  );
}

export function SiteHeader() {
  return (
    <header className="mx-auto flex max-w-[1240px] items-center justify-between px-5 py-4 sm:px-8 sm:py-5">
      <Logo />
      <nav aria-label="Main" className="flex items-center gap-7 text-[15px] text-muted">
        <a href="/#how" className="hidden no-underline hover:text-ink md:inline">How it works</a>
        <a href="/#privacy" className="hidden no-underline hover:text-ink md:inline">Privacy</a>
        <a href="/#faq" className="hidden no-underline hover:text-ink md:inline">FAQ</a>
        <a
          href="/#download"
          className="rounded-[10px] border border-line bg-panel px-4 py-2 font-semibold text-ink no-underline hover:border-faint"
        >
          Download
        </a>
      </nav>
    </header>
  );
}

export function SiteFooter() {
  return (
    <footer className="mx-auto max-w-[1240px] border-t border-line px-5 py-10 text-[14px] text-faint sm:px-8">
      <div className="flex flex-col justify-between gap-6 sm:flex-row sm:items-center">
        <Logo />
        <nav aria-label="Footer" className="flex flex-wrap gap-x-6 gap-y-2">
          <Link href="/privacy/" className="text-muted no-underline hover:text-ink">Privacy policy</Link>
          <Link href="/reset-password/" className="text-muted no-underline hover:text-ink">Reset password</Link>
          <Link href="/delete-account/" className="text-muted no-underline hover:text-ink">Delete your account</Link>
          <a href="https://github.com/danarrigo/grindset-releases/releases" className="text-muted no-underline hover:text-ink">All releases</a>
        </nav>
      </div>
      <p className="mt-6">The app source is private. This website counts visits with Cloudflare Web Analytics, which uses no cookies.</p>
    </footer>
  );
}

export function DocPage({ title, children }: { title: string; children: React.ReactNode }) {
  return (
    <>
      <SiteHeader />
      <main className="mx-auto max-w-[680px] px-5 pb-24 pt-10 sm:px-8">
        <h1 className="mb-6 text-[clamp(34px,6vw,52px)] font-bold leading-[1.05] tracking-[-0.035em]">{title}</h1>
        <div className="doc">{children}</div>
      </main>
      <SiteFooter />
    </>
  );
}

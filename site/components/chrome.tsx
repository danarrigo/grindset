import Link from "next/link";

export function Logo() {
  return (
    <Link
      href="/"
      className="pressable inline-flex items-center gap-2.5 text-[18px] font-semibold tracking-[-0.02em] text-ink no-underline"
    >
      <svg width="26" height="26" viewBox="0 0 32 32" aria-hidden="true">
        <rect width="32" height="32" rx="7.2" fill="#1c1c1e" />
        <g fill="#fff">
          <rect x="8" y="7" width="16" height="4" />
          <rect x="8" y="7" width="4" height="18" />
          <rect x="8" y="21" width="16" height="4" />
          <rect x="20" y="15" width="4" height="10" />
        </g>
        <rect x="15" y="15" width="9" height="4" fill="#30d158" />
      </svg>
      Grindset
    </Link>
  );
}

export function DownloadIcon({ className = "" }: { className?: string }) {
  return (
    <svg className={className} width="18" height="18" viewBox="0 0 20 20" fill="none" aria-hidden="true">
      <path
        d="M10 3v9.5m0 0 4-4m-4 4-4-4M4 16.5h12"
        stroke="currentColor"
        strokeWidth="1.85"
        strokeLinecap="round"
        strokeLinejoin="round"
      />
    </svg>
  );
}

export function ChevronIcon({ className = "" }: { className?: string }) {
  return (
    <svg className={className} width="15" height="15" viewBox="0 0 20 20" fill="none" aria-hidden="true">
      <path d="M7.5 4.5 13 10l-5.5 5.5" stroke="currentColor" strokeWidth="1.85" strokeLinecap="round" strokeLinejoin="round" />
    </svg>
  );
}

export const downloadHref = "/download/windows/";

export function DownloadButton({ large = false }: { large?: boolean }) {
  return (
    <a
      href={downloadHref}
      className={`pressable cta-pill inline-flex items-center gap-2.5 rounded-full bg-go font-semibold text-on-go no-underline ${
        large ? "px-7 py-4 text-[17px] tracking-[-0.01em]" : "px-5 py-2.5 text-[14px]"
      }`}
    >
      <DownloadIcon />
      Download for Windows
    </a>
  );
}

export function SiteHeader() {
  return (
    <header className="mx-auto flex max-w-[1240px] items-center px-5 pt-6 sm:px-8 sm:pt-8">
      <Logo />
    </header>
  );
}

export function SiteFooter() {
  return (
    <footer className="border-t border-line bg-band">
      <div className="mx-auto max-w-[1240px] px-5 py-12 text-[14px] text-faint sm:px-8">
        <div className="flex flex-col justify-between gap-6 sm:flex-row sm:items-center">
          <Logo />
          <nav aria-label="Footer" className="flex flex-wrap gap-x-7 gap-y-2">
            <Link href="/privacy/" className="text-muted no-underline transition-colors duration-150 hover:text-ink">
              Privacy policy
            </Link>
            <Link href="/reset-password/" className="text-muted no-underline transition-colors duration-150 hover:text-ink">
              Reset password
            </Link>
            <Link href="/delete-account/" className="text-muted no-underline transition-colors duration-150 hover:text-ink">
              Delete your account
            </Link>
            <a
              href="https://github.com/danarrigo/grindset-releases/releases"
              className="text-muted no-underline transition-colors duration-150 hover:text-ink"
            >
              All releases
            </a>
          </nav>
        </div>
        <p className="mt-7 max-w-[68ch] text-[13px] leading-relaxed">
          The app source is private. This website counts visits with Cloudflare Web Analytics, which uses no cookies.
        </p>
      </div>
    </footer>
  );
}

export function DocPage({ title, children }: { title: string; children: React.ReactNode }) {
  return (
    <>
      <SiteHeader />
      <main className="mx-auto max-w-[700px] px-5 pb-28 pt-14 sm:px-8 sm:pt-16">
        <h1 className="mb-8 text-[clamp(34px,5.5vw,52px)] font-bold leading-[1.04] tracking-[-0.038em]">{title}</h1>
        <div className="doc">{children}</div>
      </main>
      <SiteFooter />
    </>
  );
}

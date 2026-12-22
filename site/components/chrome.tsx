import Link from "next/link";

export function GMark({ className = "" }: { className?: string }) {
  return (
    <svg className={className} viewBox="0 0 32 32" aria-hidden="true">
      <rect width="32" height="32" rx="7.2" fill="#1c1c1e" />
      <g fill="#fff">
        <rect x="8" y="7" width="16" height="4" />
        <rect x="8" y="7" width="4" height="18" />
        <rect x="8" y="21" width="16" height="4" />
        <rect x="20" y="15" width="4" height="10" />
      </g>
      <rect x="15" y="15" width="9" height="4" fill="#30d158" />
    </svg>
  );
}

export function LockIcon() {
  return (
    <svg className="size-[13px] shrink-0" viewBox="0 0 20 20" aria-hidden="true">
      <rect x="4" y="8.6" width="12" height="8.8" rx="2" fill="currentColor" />
      <path d="M6.8 9V6.4a3.2 3.2 0 0 1 6.4 0V9" fill="none" stroke="currentColor" strokeWidth="1.8" />
    </svg>
  );
}

export function Logo() {
  return (
    <Link
      href="/"
      className="pressable inline-flex items-center gap-2.5 text-[18px] font-semibold tracking-[-0.02em] text-ink no-underline"
    >
      <GMark className="size-[26px]" />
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
      className={`pressable cta inline-flex items-center bg-ink font-semibold text-ground no-underline ${
        large
          ? "gap-2.5 rounded-[13px] py-[17px] pr-7 pl-6 text-[17px] tracking-[-0.012em]"
          : "gap-[7px] rounded-[9px] py-[9px] pr-3.5 pl-3 text-[14px]"
      }`}
    >
      <DownloadIcon className={large ? "" : "size-[15px]"} />
      {large ? "Download for Windows" : "Download"}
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
            <a href="/reset-password/" className="text-muted no-underline transition-colors duration-150 hover:text-ink">
              Reset password
            </a>
            <a href="/delete-account/" className="text-muted no-underline transition-colors duration-150 hover:text-ink">
              Delete your account
            </a>
            <a
              href="https://github.com/danarrigo/grindset-releases/releases"
              className="text-muted no-underline transition-colors duration-150 hover:text-ink"
            >
              All releases
            </a>
          </nav>
        </div>
        <p className="mt-7 max-w-[68ch] text-[13px] leading-relaxed">
          The{" "}
          <a
            href="https://github.com/danarrigo/grindset"
            className="text-muted underline transition-colors duration-150 hover:text-ink"
          >
            source code
          </a>{" "}
          is open under the MIT License. This website counts visits with Cloudflare Web Analytics, which uses no
          cookies.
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

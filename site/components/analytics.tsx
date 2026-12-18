"use client";

import { usePathname } from "next/navigation";
import Script from "next/script";

const sensitivePaths = ["/reset-password", "/delete-account", "/confirmed"];

export function isSensitivePath(pathname: string | null): boolean {
  if (!pathname) return false;
  const normalized = pathname.replace(/\/+$/, "") || "/";
  return sensitivePaths.some((path) => normalized === path || normalized.startsWith(`${path}/`));
}

export function Analytics({ token }: { token?: string }) {
  const pathname = usePathname();
  if (!token || isSensitivePath(pathname)) return null;
  return (
    <Script
      src="https://static.cloudflareinsights.com/beacon.min.js"
      data-cf-beacon={JSON.stringify({ token })}
      strategy="afterInteractive"
    />
  );
}

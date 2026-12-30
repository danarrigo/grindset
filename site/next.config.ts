import type { NextConfig } from "next";

const supabase = "https://fajonmibrspfdozldjap.supabase.co";

const buildCsp = (analytics: boolean) =>
  [
    "default-src 'self'",
    analytics
      ? "script-src 'self' 'unsafe-inline' https://static.cloudflareinsights.com"
      : "script-src 'self' 'unsafe-inline'",
    "style-src 'self' 'unsafe-inline'",
    "img-src 'self' data:",
    "font-src 'self'",
    "object-src 'none'",
    analytics
      ? `connect-src 'self' ${supabase} https://cloudflareinsights.com`
      : `connect-src 'self' ${supabase}`,
    "frame-ancestors 'none'",
    "base-uri 'none'",
    "form-action 'none'",
  ].join("; ");

const csp = buildCsp(true);
const strictCsp = buildCsp(false);

const config: NextConfig = {
  trailingSlash: true,
  poweredByHeader: false,
  async redirects() {
    return [
      {
        source: "/:path*",
        has: [{ type: "host", value: "www.grindset.now" }],
        destination: "https://grindset.now/:path*",
        permanent: true,
      },
    ];
  },
  async headers() {
    return [
      {
        source: "/:path*",
        headers: [
          { key: "Content-Security-Policy", value: csp },
          { key: "Referrer-Policy", value: "no-referrer" },
          { key: "X-Content-Type-Options", value: "nosniff" },
        ],
      },
      {
        source: "/reset-password/:path*",
        headers: [{ key: "Content-Security-Policy", value: strictCsp }],
      },
      {
        source: "/delete-account/:path*",
        headers: [{ key: "Content-Security-Policy", value: strictCsp }],
      },
      {
        source: "/confirmed/:path*",
        headers: [{ key: "Content-Security-Policy", value: strictCsp }],
      },
    ];
  },
};

export default config;

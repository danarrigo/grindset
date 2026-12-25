import { cleanup, render } from "@testing-library/react";
import { afterEach, expect, test, vi } from "vitest";
import { GET } from "@/app/download/windows/route";
import latest from "@/latest.json";
import { releaseDownloadPrefix, windowsInstallerForVersion } from "@/lib/release";
import nextConfig from "@/next.config";

let mockedPathname: string | null = "/";

vi.mock("next/navigation", () => ({
  usePathname: () => mockedPathname,
}));

vi.mock("next/script", () => ({
  default: (props: Record<string, unknown>) => <div data-testid="cf-beacon" data-src={String(props.src)} />,
}));

import { Analytics, isSensitivePath } from "@/components/analytics";

afterEach(() => {
  cleanup();
  mockedPathname = "/";
  delete process.env.GITHUB_TOKEN;
  vi.unstubAllGlobals();
});

test("analytics is skipped on sensitive auth routes and enabled on marketing routes", () => {
  expect(isSensitivePath("/reset-password/")).toBe(true);
  expect(isSensitivePath("/reset-password")).toBe(true);
  expect(isSensitivePath("/delete-account/")).toBe(true);
  expect(isSensitivePath("/confirmed/")).toBe(true);
  expect(isSensitivePath("/")).toBe(false);
  expect(isSensitivePath("/privacy/")).toBe(false);

  for (const path of ["/reset-password/", "/delete-account/", "/confirmed/"]) {
    mockedPathname = path;
    const { queryByTestId } = render(<Analytics token="cf-token" />);
    expect(queryByTestId("cf-beacon")).toBeNull();
    cleanup();
  }

  mockedPathname = "/";
  const { getByTestId } = render(<Analytics token="cf-token" />);
  expect(getByTestId("cf-beacon").getAttribute("data-src")).toBe("https://static.cloudflareinsights.com/beacon.min.js");
});

test("CSP enforces object-src 'none' globally and removes cloudflareinsights on sensitive routes", async () => {
  const rules = await nextConfig.headers!();
  const globalRule = rules.find((r) => r.source === "/:path*")!;
  const globalCsp = globalRule.headers.find((h) => h.key === "Content-Security-Policy")!.value;
  expect(globalCsp).toContain("object-src 'none'");
  expect(globalCsp).toContain("cloudflareinsights.com");

  for (const source of ["/reset-password/:path*", "/delete-account/:path*", "/confirmed/:path*"]) {
    const rule = rules.find((r) => r.source === source)!;
    expect(rule).toBeTruthy();
    const csp = rule.headers.find((h) => h.key === "Content-Security-Policy")!.value;
    expect(csp).toContain("object-src 'none'");
    expect(csp).not.toContain("cloudflareinsights.com");
  }
});

test("windows download route validates URL, passes User-Agent/token/timeout, sets Cache-Control, and falls back to latest.json", async () => {
  const trusted = `${releaseDownloadPrefix}v2.0.0/grindset-2.0.0-windows-x64-setup.exe`;
  const fetchMock = vi.fn().mockResolvedValue({
    ok: true,
    json: async () => ({
      assets: [{ name: "grindset-2.0.0-windows-x64-setup.exe", browser_download_url: trusted }],
    }),
  });
  vi.stubGlobal("fetch", fetchMock);
  process.env.GITHUB_TOKEN = "ghp_test";

  const okRes = await GET();
  expect(okRes.status).toBe(302);
  expect(okRes.headers.get("Location")).toBe(trusted);
  expect(okRes.headers.get("Cache-Control")).toBe("public, s-maxage=300, stale-while-revalidate=3600");
  const [, init] = fetchMock.mock.calls[0];
  expect(init.headers["User-Agent"]).toBe("grindset-site");
  expect(init.headers.Authorization).toBe("Bearer ghp_test");
  expect(init.signal).toBeInstanceOf(AbortSignal);
  expect(init.cache).toBe("no-store");

  fetchMock.mockResolvedValueOnce({
    ok: true,
    json: async () => ({
      assets: [{ name: "grindset-2.0.0-windows-x64-setup.exe", browser_download_url: "https://evil.example/a.exe" }],
    }),
  });
  const untrustedRes = await GET();
  expect(untrustedRes.status).toBe(302);
  expect(untrustedRes.headers.get("Location")).toBe(windowsInstallerForVersion(latest.version));
  expect(untrustedRes.headers.get("Cache-Control")).toBe("public, s-maxage=300, stale-while-revalidate=3600");

  fetchMock.mockRejectedValueOnce(new Error("timeout"));
  const fallbackRes = await GET();
  expect(fallbackRes.status).toBe(302);
  expect(fallbackRes.headers.get("Location")).toBe(windowsInstallerForVersion(latest.version));
});

test("windows download route is not prerendered, so the button does not stay on the previous release", async () => {
  const route = await import("@/app/download/windows/route");
  expect(route).not.toHaveProperty("revalidate");
});

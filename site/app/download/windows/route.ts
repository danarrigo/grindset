import latest from "@/latest.json";
import { releasesPage, windowsInstaller, windowsInstallerForVersion } from "@/lib/release";

export const revalidate = 300;

const cacheControl = "public, s-maxage=300, stale-while-revalidate=3600";

function redirect(location: string) {
  return new Response(null, {
    status: 302,
    headers: { Location: location, "Cache-Control": cacheControl },
  });
}

export async function GET() {
  const headers: Record<string, string> = {
    Accept: "application/vnd.github+json",
    "User-Agent": "grindset-site",
  };
  if (process.env.GITHUB_TOKEN) {
    headers.Authorization = `Bearer ${process.env.GITHUB_TOKEN}`;
  }
  try {
    const response = await fetch("https://api.github.com/repos/danarrigo/grindset-releases/releases/latest", {
      headers,
      signal: AbortSignal.timeout(4000),
      next: { revalidate: 300 },
    });
    if (response.ok) {
      const installer = windowsInstaller(await response.json());
      if (installer) return redirect(installer);
    }
  } catch {}
  return redirect(windowsInstallerForVersion(latest.version) ?? releasesPage);
}

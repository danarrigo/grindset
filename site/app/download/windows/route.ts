import { publishedFeed, releasesPage, windowsInstaller, windowsInstallerForVersion } from "@/lib/release";

const cacheControl = "public, s-maxage=300, stale-while-revalidate=3600";

function redirect(location: string) {
  return new Response(null, {
    status: 302,
    headers: { Location: location, "Cache-Control": cacheControl },
  });
}

async function read(url: string, headers: Record<string, string>) {
  try {
    const response = await fetch(url, { headers, signal: AbortSignal.timeout(4000), cache: "no-store" });
    return response.ok ? await response.json() : null;
  } catch {
    return null;
  }
}

export async function GET() {
  const headers: Record<string, string> = {
    Accept: "application/vnd.github+json",
    "User-Agent": "grindset-site",
  };
  if (process.env.GITHUB_TOKEN) {
    headers.Authorization = `Bearer ${process.env.GITHUB_TOKEN}`;
  }
  const release = await read("https://api.github.com/repos/danarrigo/grindset-releases/releases/latest", headers);
  const installer = release && windowsInstaller(release);
  if (installer) return redirect(installer);
  const feed = await read(publishedFeed, {});
  return redirect(windowsInstallerForVersion(feed?.version) ?? releasesPage);
}

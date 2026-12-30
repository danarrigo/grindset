export const releasesPage = "https://github.com/danarrigo/grindset-releases/releases/latest";
export const releaseDownloadPrefix = "https://github.com/danarrigo/grindset-releases/releases/download/";
// Changes once a release's files are up, unlike this site's own latest.json.
export const publishedFeed = "https://danarrigo.github.io/grindset-releases/latest.json";
export const firefoxAddon = "https://addons.mozilla.org/en-US/firefox/addon/grindset-for-windows/";

type Release = { assets?: { name: string; browser_download_url: string }[] };

export function windowsInstaller(release: Release): string | null {
  const asset = release.assets?.find(
    (a) =>
      /^grindset-[\d.]+-windows-x64-setup\.exe$/.test(a.name) &&
      typeof a.browser_download_url === "string" &&
      a.browser_download_url.startsWith(releaseDownloadPrefix),
  );
  return asset?.browser_download_url ?? null;
}

export function windowsInstallerForVersion(version: unknown): string | null {
  if (typeof version !== "string" || !/^\d+\.\d+\.\d+$/.test(version)) return null;
  return `${releaseDownloadPrefix}v${version}/grindset-${version}-windows-x64-setup.exe`;
}

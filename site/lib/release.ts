export const releasesPage = "https://github.com/danarrigo/grindset-releases/releases/latest";
export const firefoxAddon = "https://addons.mozilla.org/en-US/firefox/addon/grindset-for-windows/";

type Release = { assets?: { name: string; browser_download_url: string }[] };

export function windowsInstaller(release: Release): string | null {
  const asset = release.assets?.find((a) => /^grindset-[\d.]+-windows-x64-setup\.exe$/.test(a.name));
  return asset?.browser_download_url ?? null;
}

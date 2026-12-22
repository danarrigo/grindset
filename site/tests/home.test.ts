import { expect, test } from "vitest";
import { releaseDownloadPrefix, windowsInstaller, windowsInstallerForVersion } from "@/lib/release";
import { clock } from "@/lib/timer";

test("the download picks only a trusted Windows installer URL", () => {
  const trusted = `${releaseDownloadPrefix}v1.6.35/grindset-1.6.35-windows-x64-setup.exe`;
  const release = {
    assets: [
      { name: "grindset-1.6.35-windows-x64-portable.zip", browser_download_url: `${releaseDownloadPrefix}v1.6.35/zip` },
      { name: "grindset-1.6.35-android-arm64.apk", browser_download_url: `${releaseDownloadPrefix}v1.6.35/apk` },
      { name: "grindset-1.6.35-windows-x64-setup.exe", browser_download_url: trusted },
    ],
  };
  expect(windowsInstaller(release)).toBe(trusted);
  expect(
    windowsInstaller({
      assets: [{ name: "grindset-1.6.35-windows-x64-setup.exe", browser_download_url: "https://evil.example/setup.exe" }],
    }),
  ).toBeNull();
  expect(windowsInstaller({ assets: [] })).toBeNull();
  expect(windowsInstaller({})).toBeNull();
  expect(windowsInstallerForVersion("1.7.5")).toBe(`${releaseDownloadPrefix}v1.7.5/grindset-1.7.5-windows-x64-setup.exe`);
  expect(windowsInstallerForVersion("1.7.5-beta.1")).toBeNull();
});

test("the demo clock shows whole seconds and never goes below zero", () => {
  expect(clock(18 * 60)).toBe("18:00");
  expect(clock(65.9)).toBe("01:05");
  expect(clock(-3)).toBe("00:00");
});

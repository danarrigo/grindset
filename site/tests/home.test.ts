import { expect, test } from "vitest";
import { windowsInstaller } from "@/lib/release";
import { clock, remainingAt, sessionSeconds } from "@/lib/timer";

test("the download picks the Windows installer, not the portable zip or the APK", () => {
  const release = {
    assets: [
      { name: "grindset-1.6.35-windows-x64-portable.zip", browser_download_url: "zip" },
      { name: "grindset-1.6.35-android-arm64.apk", browser_download_url: "apk" },
      { name: "grindset-1.6.35-windows-x64-setup.exe", browser_download_url: "exe" },
    ],
  };
  expect(windowsInstaller(release)).toBe("exe");
  expect(windowsInstaller({ assets: [] })).toBeNull();
  expect(windowsInstaller({})).toBeNull();
});

test("the demo timer counts down and restarts instead of stopping at zero", () => {
  expect(clock(18 * 60)).toBe("18:00");
  expect(clock(65.9)).toBe("01:05");
  expect(remainingAt(18 * 60, 60)).toBe(17 * 60);
  expect(remainingAt(10, 15)).toBe(sessionSeconds - 5);
});

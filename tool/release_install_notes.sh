#!/usr/bin/env bash
# Prints the "Which file do I need?" section that every public release ends
# with. Usage: tool/release_install_notes.sh VERSION RELEASE_DIR
# It lists only the files that are really in RELEASE_DIR.
set -euo pipefail

version="$1"
dir="$2"
has() { [ -f "$dir/$1" ]; }

echo
echo "## Which file do I need?"
echo
if has "grindset-$version-windows-x64-setup.exe"; then
  echo "- **Windows 10 or 11:** \`grindset-$version-windows-x64-setup.exe\` installs Grindset. To update, run the new installer over your current version. The installer isn't code-signed yet, so Windows SmartScreen may warn you on first run: choose **More info**, then **Run anyway**. Only do this with a file from this page or grindset.now, and never turn off security protections."
fi
if has "grindset-$version-windows-x64-portable.zip"; then
  echo "- **Windows without installing:** \`grindset-$version-windows-x64-portable.zip\`. Unzip it to a folder you keep and run \`grindset.exe\` in its \`Grindset\` folder."
fi
if has "grindset-$version-firefox.xpi"; then
  echo "- **Firefox, Zen and other Firefox-based browsers:** install [Grindset for Windows](https://addons.mozilla.org/en-US/firefox/addon/grindset-for-windows/) from Mozilla's add-on site, or open \`grindset-$version-firefox.xpi\` in the browser. Mozilla signed it. It needs the Windows app."
fi
if has "grindset-$version-browser-extension.zip"; then
  echo "- **Chrome, Edge, Brave or Opera:** \`grindset-$version-browser-extension.zip\`. It isn't in a store yet, so you load it yourself:"
  echo "  1. Unzip it somewhere you keep. The browser loads the extension from the \`grindset-browser-extension\` folder inside, so don't delete it."
  echo "  2. Open the browser's extensions page (\`chrome://extensions\`, \`edge://extensions\`, \`brave://extensions\` or \`opera://extensions\`), turn on **Developer mode** and choose **Load unpacked**. Pick the \`grindset-browser-extension\` folder."
  echo "  3. In Grindset on Windows, open **Settings** and choose **Pair** next to Browser extension. Enter the six-digit code in the extension. The code works for five minutes."
  echo "  4. To update, unzip the new version over the same place and choose **Reload** on the extensions page."
fi
if has "grindset-$version-android-arm64.apk"; then
  echo "- **Android:** Grindset for Android is coming soon. \`grindset-$version-android-arm64.apk\` is an early test build for 64-bit ARM phones, not the launch version. If you test it, install each new APK over the last one. Uninstalling first deletes the data on the phone."
fi
if has "SHA256SUMS.txt"; then
  echo "- **Checking a download:** \`SHA256SUMS.txt\` lists each file's SHA-256 checksum. On Windows, run \`Get-FileHash <file>\` in PowerShell and compare. On Linux or macOS, run \`sha256sum -c SHA256SUMS.txt\` in the download folder."
fi
if has "android-signing-certificate.txt"; then
  echo "- **\`android-signing-certificate.txt\`:** the certificate the APK is signed with. It is the same for every release, so an update installs over the last one."
fi
echo
echo "Grindset is a personal-use preview. No store has reviewed these files, and it is not a tamper-proof lock: quitting or uninstalling it, revoked permissions or force-stop can stop it."

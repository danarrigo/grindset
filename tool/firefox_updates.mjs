// Writes the update manifest that sideloaded 1.6.34 installs poll through their
// gecko update_url, moving them to the AMO listing: node tool/firefox_updates.mjs <version>
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

export const releasesRepository = "danarrigo/grindset-releases";

export function xpiName(version) {
  return `grindset-${version}-firefox.xpi`;
}

export function firefoxUpdates(manifest, version) {
  if (manifest.version !== version) {
    throw new Error(`extension/manifest.json names ${manifest.version}, not ${version}.`);
  }
  const gecko = manifest.browser_specific_settings.gecko;
  return {
    addons: {
      [gecko.id]: {
        updates: [
          {
            version,
            update_link: `https://github.com/${releasesRepository}/releases/download/v${version}/${xpiName(version)}`,
            applications: { gecko: { strict_min_version: gecko.strict_min_version } },
          },
        ],
      },
    },
  };
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const version = process.argv[2];
  if (!version) {
    console.error("Usage: node tool/firefox_updates.mjs <version>");
    process.exit(1);
  }
  const manifest = JSON.parse(readFileSync(new URL("../extension/manifest.json", import.meta.url), "utf8"));
  process.stdout.write(`${JSON.stringify(firefoxUpdates(manifest, version), null, 2)}\n`);
}

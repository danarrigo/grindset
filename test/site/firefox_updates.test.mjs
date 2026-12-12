import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

import { firefoxUpdates, xpiName } from "../../tool/firefox_updates.mjs";

const manifest = JSON.parse(readFileSync(new URL("../../extension/manifest.json", import.meta.url), "utf8"));

test("the extension polls the update feed the site publishes", () => {
  assert.equal(manifest.browser_specific_settings.gecko.update_url, "https://grindset.now/firefox/updates.json");
});

test("the update feed points at the signed xpi on the release", () => {
  const feed = firefoxUpdates(manifest, manifest.version);
  const updates = feed.addons["grindset-extension@grindset.app"].updates;
  assert.deepEqual(updates, [
    {
      version: manifest.version,
      update_link: `https://github.com/danarrigo/grindset-releases/releases/download/v${manifest.version}/grindset-${manifest.version}-firefox.xpi`,
      applications: { gecko: { strict_min_version: "128.0" } },
    },
  ]);
  assert.equal(xpiName("2.0.0"), "grindset-2.0.0-firefox.xpi");
});

test("the update feed refuses a version the manifest does not name", () => {
  assert.throws(() => firefoxUpdates(manifest, "0.0.1"), /names .* not 0\.0\.1/);
});

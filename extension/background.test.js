import test from "node:test";
import assert from "node:assert/strict";
import {readFileSync} from "node:fs";

const manifest = JSON.parse(readFileSync(new URL("manifest.json", import.meta.url), "utf8"));

// Source: the approved plan's update notice. The extension tells the app its
// manifest version, so the app can say when it is out of date.
test("the rules request names the browser and the manifest version", async () => {
  const listeners = {};
  const event = name => ({addListener: listener => { listeners[name] = listener; }});
  const asked = [];
  globalThis.chrome = {
    runtime: {getManifest: () => manifest, getURL: path => `chrome-extension://fixture/${path}`, onMessage: event("message"), onInstalled: event("installed"), onStartup: event("startup")},
    storage: {local: {get: async () => ({token: "paired"}), remove: async () => {}}},
    declarativeNetRequest: {getDynamicRules: async () => [], updateDynamicRules: async () => {}},
    action: {setBadgeBackgroundColor: async () => {}, setBadgeText: async () => {}, setTitle: async () => {}, onClicked: event("clicked")},
    tabs: {query: async () => [], onActivated: event("activated"), onUpdated: event("updated")},
    windows: {onFocusChanged: event("focus")},
    idle: {onStateChanged: event("idle")},
    alarms: {onAlarm: event("alarm")},
  };
  globalThis.fetch = async url => {
    asked.push(new URL(url));
    return {ok: true, status: 200, json: async () => ({enabled: false})};
  };
  await import("./background.js");
  await listeners.alarm();
  assert.equal(asked[0].pathname, "/v1/rules");
  assert.deepEqual(Object.fromEntries(asked[0].searchParams), {browser: "chrome", version: manifest.version});
});

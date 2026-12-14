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

test("transient tab or window errors do not clear website blocking rules", async () => {
  const listeners = {};
  const event = name => ({addListener: listener => { listeners[name] = listener; }});
  let currentRules = [];
  let windowLookupShouldFail = false;
  let tabUpdateShouldFail = false;
  globalThis.chrome = {
    runtime: {getManifest: () => manifest, getURL: path => `chrome-extension://fixture/${path}`, onMessage: event("message"), onInstalled: event("installed"), onStartup: event("startup")},
    storage: {local: {get: async () => ({token: "paired"}), remove: async () => {}}},
    declarativeNetRequest: {
      getDynamicRules: async () => currentRules,
      updateDynamicRules: async ({addRules}) => { currentRules = addRules; },
    },
    action: {setBadgeBackgroundColor: async () => {}, setBadgeText: async () => {}, setTitle: async () => {}, onClicked: event("clicked")},
    tabs: {
      query: async () => [{id: 7, windowId: 9, url: "https://youtube.com/"}],
      update: async () => { if (tabUpdateShouldFail) throw new Error("No tab with id: 7"); },
      onActivated: event("activated"),
      onUpdated: event("updated"),
    },
    windows: {
      get: async () => {
        if (windowLookupShouldFail) throw new Error("No window with id: 9");
        return {focused: true};
      },
      onFocusChanged: event("focus"),
    },
    idle: {queryState: async () => "active", onStateChanged: event("idle")},
    alarms: {onAlarm: event("alarm")},
  };
  globalThis.fetch = async () => ({
    ok: true,
    status: 200,
    json: async () => ({enabled: true, blocked: [{domain: "youtube.com", reason: "Lock hours"}]}),
  });
  await import(`./background.js?case=${Date.now()}`);

  // Apply rules while chrome.tabs.update throws (tab closed mid-redirect).
  tabUpdateShouldFail = true;
  await listeners.alarm();
  assert.equal(currentRules.length, 1);

  // Event-driven report when chrome.windows.get throws (window closed mid-query).
  tabUpdateShouldFail = false;
  windowLookupShouldFail = true;
  await listeners.activated();
  await new Promise(resolve => setTimeout(resolve, 20));
  assert.equal(currentRules.length, 1);
});

test("apply redirects blocked tabs across all windows and unfocused content heartbeats are ignored", async () => {
  const listeners = {};
  const event = name => ({addListener: listener => { listeners[name] = listener; }});
  const updatedTabs = [];
  const observations = [];
  globalThis.chrome = {
    runtime: {getManifest: () => manifest, getURL: path => `chrome-extension://fixture/${path}`, onMessage: event("message"), onInstalled: event("installed"), onStartup: event("startup")},
    storage: {local: {get: async () => ({token: "paired"}), remove: async () => {}}},
    declarativeNetRequest: {getDynamicRules: async () => [], updateDynamicRules: async () => {}},
    action: {setBadgeBackgroundColor: async () => {}, setBadgeText: async () => {}, setTitle: async () => {}, onClicked: event("clicked")},
    tabs: {
      query: async filter => {
        if (Object.keys(filter).length === 0) {
          return [
            {id: 1, windowId: 10, active: true, url: "https://docs.example.com/"},
            {id: 2, windowId: 20, active: false, url: "https://youtube.com/watch?v=1"},
          ];
        }
        return [{id: 1, windowId: 10, active: true, url: "https://docs.example.com/"}];
      },
      update: async (id, patch) => { updatedTabs.push({id, ...patch}); },
      onActivated: event("activated"),
      onUpdated: event("updated"),
    },
    windows: {
      get: async id => ({focused: id === 10}),
      onFocusChanged: event("focus"),
    },
    idle: {queryState: async () => "active", onStateChanged: event("idle")},
    alarms: {onAlarm: event("alarm")},
  };
  globalThis.fetch = async (url, init = {}) => {
    const parsed = new URL(url);
    if (parsed.pathname === "/v1/rules") {
      return {ok: true, status: 200, json: async () => ({enabled: true, blocked: [{domain: "youtube.com", reason: "Focus"}]})};
    }
    if (parsed.pathname === "/v1/observation") {
      observations.push(JSON.parse(init.body));
      return {ok: true, status: 200, json: async () => ({})};
    }
    return {ok: true, status: 200, json: async () => ({})};
  };
  await import(`./background.js?case=${Date.now() + 1}`);
  await listeners.alarm();
  assert.equal(updatedTabs.length, 1);
  assert.equal(updatedTabs[0].id, 2);
  assert.ok(updatedTabs[0].url.startsWith("chrome-extension://fixture/blocked.html#youtube.com|"));

  observations.length = 0;
  listeners.message(
    {type: "heartbeat", visible: false, mediaPlaying: false},
    {tab: {id: 2, windowId: 20, active: false, url: "https://docs.example.com/"}},
    () => {},
  );
  await new Promise(resolve => setTimeout(resolve, 20));
  assert.deepEqual(observations, []);
});

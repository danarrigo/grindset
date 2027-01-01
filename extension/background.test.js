import test from "node:test";
import assert from "node:assert/strict";
import {readFileSync} from "node:fs";

const manifest = JSON.parse(readFileSync(new URL("manifest.json", import.meta.url), "utf8"));

// The background's own heartbeats run only when a test says so.
const beats = new Set();
const {setTimeout: startTimer, clearTimeout: stopTimer} = globalThis;
globalThis.setTimeout = (run, delay, ...rest) => {
  if (delay !== 5000 && delay !== 7500) return startTimer(run, delay, ...rest);
  const beat = {run, delay};
  beats.add(beat);
  return beat;
};
globalThis.clearTimeout = timer => { if (!beats.delete(timer)) stopTimer(timer); };
const settle = () => new Promise(resolve => startTimer(resolve, 20));
async function nextBeat() {
  const [beat] = beats;
  beats.delete(beat);
  beat.run();
  await settle();
}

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

test("manifest restricts web_accessible_resources and forbids framing extension pages", () => {
  assert.deepEqual(manifest.web_accessible_resources, [{resources: ["blocked.html"], matches: ["<all_urls>"]}]);
  assert.ok(manifest.content_security_policy.extension_pages.includes("frame-ancestors 'none'"));
});

test("top-level init sets TRUSTED_CONTEXTS access level and ensures grindset alarm idempotently", async () => {
  const listeners = {};
  const event = name => ({addListener: listener => { listeners[name] = listener; }});
  const accessLevels = [];
  const createdAlarms = [];
  let alarmPresent = null;
  globalThis.chrome = {
    runtime: {getManifest: () => manifest, getURL: path => `chrome-extension://fixture/${path}`, onMessage: event("message"), onInstalled: event("installed"), onStartup: event("startup")},
    storage: {
      local: {
        get: async () => ({token: "paired"}),
        set: async () => {},
        remove: async () => {},
        setAccessLevel: async level => { accessLevels.push(level); },
      },
    },
    declarativeNetRequest: {getDynamicRules: async () => [], updateDynamicRules: async () => {}},
    action: {setBadgeBackgroundColor: async () => {}, setBadgeText: async () => {}, setTitle: async () => {}, onClicked: event("clicked")},
    tabs: {query: async () => [], onActivated: event("activated"), onUpdated: event("updated")},
    windows: {get: async () => ({focused: true}), onFocusChanged: event("focus")},
    idle: {queryState: async () => "active", onStateChanged: event("idle")},
    alarms: {
      get: async name => (name === "grindset" ? alarmPresent : null),
      create: async (name, info) => { alarmPresent = {name, ...info}; createdAlarms.push({name, info}); },
      onAlarm: event("alarm"),
    },
  };
  globalThis.fetch = async () => ({ok: true, status: 200, json: async () => ({enabled: false})});

  await import(`./background.js?case=init-${Date.now()}`);
  await new Promise(resolve => setTimeout(resolve, 20));
  assert.deepEqual(accessLevels, [{accessLevel: "TRUSTED_CONTEXTS"}]);
  assert.deepEqual(createdAlarms, [{name: "grindset", info: {periodInMinutes: 0.5}}]);

  // Second load with alarm already present does not recreate it.
  await import(`./background.js?case=init2-${Date.now() + 1}`);
  await new Promise(resolve => setTimeout(resolve, 20));
  assert.equal(accessLevels.length, 2);
  assert.equal(createdAlarms.length, 1);
});

test("transient poll and event failures keep rules until consecutive failures exceed grace window", async () => {
  const listeners = {};
  const event = name => ({addListener: listener => { listeners[name] = listener; }});
  let currentRules = [];
  let shouldFail = false;
  globalThis.chrome = {
    runtime: {getManifest: () => manifest, getURL: path => `chrome-extension://fixture/${path}`, onMessage: event("message"), onInstalled: event("installed"), onStartup: event("startup")},
    storage: {local: {get: async () => ({token: "paired"}), remove: async () => {}}},
    declarativeNetRequest: {
      getDynamicRules: async () => currentRules,
      updateDynamicRules: async ({addRules}) => { currentRules = addRules; },
    },
    action: {setBadgeBackgroundColor: async () => {}, setBadgeText: async () => {}, setTitle: async () => {}, onClicked: event("clicked")},
    tabs: {
      query: async () => [{id: 1, windowId: 10, active: true, url: "https://example.com/"}],
      update: async () => {},
      onActivated: event("activated"),
      onUpdated: event("updated"),
    },
    windows: {get: async () => ({focused: true}), onFocusChanged: event("focus")},
    idle: {queryState: async () => "active", onStateChanged: event("idle")},
    alarms: {onAlarm: event("alarm")},
  };
  globalThis.fetch = async () => {
    if (shouldFail) throw new Error("timeout");
    return {ok: true, status: 200, json: async () => ({enabled: true, blocked: [{domain: "youtube.com"}]})};
  };

  const realNow = Date.now;
  let clock = 1_000_000;
  Date.now = () => clock;
  try {
    await import(`./background.js?case=grace-${realNow()}`);
    await listeners.alarm();
    assert.equal(currentRules.length, 1);

    // Single transient failure from tab/window events must not wipe rules.
    shouldFail = true;
    await listeners.activated();
    await listeners.focus();
    assert.equal(currentRules.length, 1);

    // Three rapid failures inside 30s grace window must not wipe rules.
    await listeners.alarm();
    clock += 5000;
    await listeners.alarm();
    clock += 5000;
    await listeners.alarm();
    assert.equal(currentRules.length, 1);

    // Once >= 30s elapsed with consecutive failures, rules are cleared.
    clock += 25000;
    await listeners.alarm();
    assert.equal(currentRules.length, 0);
  } finally {
    Date.now = realNow;
  }
});

test("tabs.onUpdated filters background tabs, preserves mediaPlaying, and sends per-session instance ID", async () => {
  const listeners = {};
  const event = name => ({addListener: listener => { listeners[name] = listener; }});
  const heartbeats = [];
  const sessionStore = {};
  let activeTab = {id: 5, windowId: 10, active: true, audible: false, url: "https://youtube.com/watch?v=1"};
  let focusedWindowId = 10;

  globalThis.chrome = {
    runtime: {getManifest: () => manifest, getURL: path => `chrome-extension://fixture/${path}`, onMessage: event("message"), onInstalled: event("installed"), onStartup: event("startup")},
    storage: {
      local: {get: async () => ({token: "paired"}), remove: async () => {}},
      session: {
        get: async key => ({[key]: sessionStore[key]}),
        set: async patch => { Object.assign(sessionStore, patch); },
      },
    },
    declarativeNetRequest: {getDynamicRules: async () => [], updateDynamicRules: async () => {}},
    action: {setBadgeBackgroundColor: async () => {}, setBadgeText: async () => {}, setTitle: async () => {}, onClicked: event("clicked")},
    tabs: {
      query: async () => [activeTab],
      update: async () => {},
      onActivated: event("activated"),
      onUpdated: event("updated"),
    },
    windows: {
      get: async id => ({focused: id === focusedWindowId}),
      onFocusChanged: event("focus"),
    },
    idle: {queryState: async () => "active", onStateChanged: event("idle")},
    alarms: {onAlarm: event("alarm")},
  };
  globalThis.fetch = async (url, init = {}) => {
    const parsed = new URL(url);
    if (parsed.pathname === "/v1/heartbeat") {
      heartbeats.push(JSON.parse(init.body));
      return {ok: true, status: 200, json: async () => ({enabled: true})};
    }
    return {ok: true, status: 200, json: async () => ({enabled: true, blocked: []})};
  };

  await import(`./background.js?case=media-${Date.now()}`);

  // Content script reports mediaPlaying: true on active tab.
  await new Promise(resolve => listeners.message(
    {type: "heartbeat", focused: true, mediaPlaying: true},
    {tab: activeTab, frameId: 0},
    resolve,
  ));
  assert.equal(heartbeats.length, 1);
  assert.equal(heartbeats[0].mediaPlaying, true);
  assert.equal(typeof heartbeats[0].instance, "string");
  assert.ok(heartbeats[0].instance.length >= 16);
  assert.equal(sessionStore.instance, heartbeats[0].instance);

  // Background tab update must be ignored completely.
  await listeners.updated(99, {status: "complete"}, {id: 99, windowId: 10, active: false, url: "https://bg.example.com/"});
  assert.equal(heartbeats.length, 1);

  // Active tab in unfocused window must be ignored completely.
  await listeners.updated(88, {url: "https://other.example.com/"}, {id: 88, windowId: 20, active: true, url: "https://other.example.com/"});
  assert.equal(heartbeats.length, 1);

  // Active tab update in focused window preserves mediaPlaying: true and reuses instance ID.
  await listeners.updated(5, {status: "complete"}, activeTab);
  assert.equal(heartbeats.length, 2);
  assert.equal(heartbeats[1].mediaPlaying, true);
  assert.equal(heartbeats[1].instance, heartbeats[0].instance);

  // Switching to an audible tab without a content-script heartbeat reports mediaPlaying: true.
  activeTab = {id: 6, windowId: 10, active: true, audible: true, url: "https://spotify.com/"};
  await listeners.updated(6, {status: "complete"}, activeTab);
  assert.equal(heartbeats.length, 3);
  assert.equal(heartbeats[2].mediaPlaying, true);

  // Switching to a silent different tab resets mediaPlaying to false.
  activeTab = {id: 7, windowId: 10, active: true, audible: false, url: "https://docs.example.com/"};
  await listeners.updated(7, {status: "complete"}, activeTab);
  assert.equal(heartbeats.length, 4);
  assert.equal(heartbeats[3].mediaPlaying, false);
});

test("detects Brave and Opera separately from Chrome, and Vivaldi as Chrome", async () => {
  const originalNavigator = Object.getOwnPropertyDescriptor(globalThis, "navigator");
  const cases = [
    {nav: {userAgent: "Mozilla/5.0 Chrome/124.0.0.0 Safari/537.36 OPR/110.0.0.0"}, expected: "opera"},
    {nav: {userAgent: "Mozilla/5.0 Chrome/124.0.0.0 Safari/537.36 Vivaldi/6.7.3329.24"}, expected: "chrome"},
    {nav: {userAgent: "Mozilla/5.0 Chrome/124.0.0.0 Safari/537.36", brave: {}}, expected: "brave"},
  ];
  try {
    for (const [idx, item] of cases.entries()) {
      Object.defineProperty(globalThis, "navigator", {value: item.nav, configurable: true});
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
      await import(`./background.js?case=fork-${idx}-${Date.now()}`);
      await listeners.alarm();
      assert.equal(asked[0].searchParams.get("browser"), item.expected);
    }
  } finally {
    if (originalNavigator) Object.defineProperty(globalThis, "navigator", originalNavigator);
  }
});

test("heartbeats say whether the browser window is focused, even on pages without a web domain", async () => {
  const listeners = {};
  const event = name => ({addListener: listener => { listeners[name] = listener; }});
  const heartbeats = [];
  let activeTab = {id: 1, windowId: 10, active: true, url: "chrome://newtab/"};
  let focusedWindowId = 10;
  let idleState = "active";
  globalThis.chrome = {
    runtime: {getManifest: () => manifest, getURL: path => `chrome-extension://fixture/${path}`, onMessage: event("message"), onInstalled: event("installed"), onStartup: event("startup")},
    storage: {local: {get: async () => ({token: "paired"}), remove: async () => {}}},
    declarativeNetRequest: {getDynamicRules: async () => [], updateDynamicRules: async () => {}},
    action: {setBadgeBackgroundColor: async () => {}, setBadgeText: async () => {}, setTitle: async () => {}, onClicked: event("clicked")},
    tabs: {query: async () => [activeTab], update: async () => {}, onActivated: event("activated"), onUpdated: event("updated")},
    windows: {get: async id => ({focused: id === focusedWindowId}), onFocusChanged: event("focus")},
    idle: {queryState: async () => idleState, onStateChanged: event("idle")},
    alarms: {onAlarm: event("alarm")},
  };
  globalThis.fetch = async (url, init = {}) => {
    if (new URL(url).pathname === "/v1/heartbeat") heartbeats.push(JSON.parse(init.body));
    return {ok: true, status: 200, json: async () => ({enabled: true, blocked: []})};
  };
  await import(`./background.js?case=window-focus-${Date.now()}`);

  await listeners.focus();
  assert.equal(heartbeats.at(-1).focused, false);
  assert.equal(heartbeats.at(-1).domain, null);
  assert.equal(heartbeats.at(-1).windowFocused, true);

  activeTab = {id: 2, windowId: 10, active: true, url: "chrome-extension://fixture/blocked.html#youtube.com|https://youtube.com/"};
  await listeners.activated();
  assert.equal(heartbeats.at(-1).focused, false);
  assert.equal(heartbeats.at(-1).windowFocused, true);

  activeTab = {id: 3, windowId: 10, active: true, url: "https://docs.example.com/"};
  await listeners.activated();
  assert.equal(heartbeats.at(-1).focused, true);
  assert.equal(heartbeats.at(-1).windowFocused, true);

  activeTab = {id: 1, windowId: 10, active: true, url: "chrome://newtab/"};
  const before = heartbeats.length;
  await listeners.alarm();
  assert.equal(heartbeats.length, before + 1);
  assert.equal(heartbeats.at(-1).windowFocused, true);

  focusedWindowId = 20;
  await listeners.focus();
  assert.equal(heartbeats.at(-1).focused, false);
  assert.equal(heartbeats.at(-1).windowFocused, false);
});

test("a failed heartbeat still refreshes, so a lost pairing clears blocking at once", async () => {
  const listeners = {};
  const event = name => ({addListener: listener => { listeners[name] = listener; }});
  let currentRules = [];
  let token = "paired";
  const asked = [];
  globalThis.chrome = {
    runtime: {getManifest: () => manifest, getURL: path => `chrome-extension://fixture/${path}`, onMessage: event("message"), onInstalled: event("installed"), onStartup: event("startup")},
    storage: {local: {get: async () => ({token}), remove: async () => { token = undefined; }}},
    declarativeNetRequest: {
      getDynamicRules: async () => currentRules,
      updateDynamicRules: async ({addRules}) => { currentRules = addRules; },
    },
    action: {setBadgeBackgroundColor: async () => {}, setBadgeText: async () => {}, setTitle: async () => {}, onClicked: event("clicked")},
    tabs: {query: async () => [{id: 1, windowId: 10, active: true, url: "https://example.com/"}], update: async () => {}, onActivated: event("activated"), onUpdated: event("updated")},
    windows: {get: async () => ({focused: true}), onFocusChanged: event("focus")},
    idle: {queryState: async () => "active", onStateChanged: event("idle")},
    alarms: {onAlarm: event("alarm")},
  };
  let unpaired = false;
  globalThis.fetch = async url => {
    asked.push(new URL(url).pathname);
    if (unpaired) return {ok: false, status: 401, json: async () => ({})};
    return {ok: true, status: 200, json: async () => ({enabled: true, blocked: [{domain: "youtube.com"}]})};
  };
  await import(`./background.js?case=heartbeat-fails-${Date.now()}`);
  await listeners.alarm();
  assert.equal(currentRules.length, 1);

  unpaired = true;
  asked.length = 0;
  await listeners.activated();
  await new Promise(resolve => setTimeout(resolve, 20));
  assert.deepEqual(asked, ["/v1/heartbeat"]);
  assert.equal(token, undefined);
  assert.equal(currentRules.length, 0, "the refresh after the failed heartbeat clears blocking");
});

test("failed polls keep counting across a service worker restart", async () => {
  const listeners = {};
  const event = name => ({addListener: listener => { listeners[name] = listener; }});
  let currentRules = [];
  let shouldFail = false;
  const session = {};
  const install = () => {
    globalThis.chrome = {
      runtime: {getManifest: () => manifest, getURL: path => `chrome-extension://fixture/${path}`, onMessage: event("message"), onInstalled: event("installed"), onStartup: event("startup")},
      storage: {
        local: {get: async () => ({token: "paired"}), remove: async () => {}},
        session: {
          get: async keys => Object.fromEntries([keys].flat().map(key => [key, session[key]])),
          set: async patch => { Object.assign(session, patch); },
        },
      },
      declarativeNetRequest: {
        getDynamicRules: async () => currentRules,
        updateDynamicRules: async ({addRules}) => { currentRules = addRules; },
      },
      action: {setBadgeBackgroundColor: async () => {}, setBadgeText: async () => {}, setTitle: async () => {}, onClicked: event("clicked")},
      tabs: {query: async () => [], update: async () => {}, onActivated: event("activated"), onUpdated: event("updated")},
      windows: {get: async () => ({focused: true}), onFocusChanged: event("focus")},
      idle: {queryState: async () => "active", onStateChanged: event("idle")},
      alarms: {onAlarm: event("alarm")},
    };
  };
  install();
  globalThis.fetch = async () => {
    if (shouldFail) throw new Error("timeout");
    return {ok: true, status: 200, json: async () => ({enabled: true, blocked: [{domain: "youtube.com"}]})};
  };
  const realNow = Date.now;
  let clock = 2_000_000;
  Date.now = () => clock;
  try {
    await import(`./background.js?case=restart-a-${realNow()}`);
    await listeners.alarm();
    assert.equal(currentRules.length, 1);
    shouldFail = true;
    await listeners.alarm();
    clock += 15000;
    await listeners.alarm();
    assert.equal(session.failedPolls, 2);
    assert.equal(session.firstFailureAt, 2_000_000);

    // The worker restarts: module state is gone, session storage is not.
    install();
    await import(`./background.js?case=restart-b-${realNow()}`);
    clock += 15000;
    await listeners.alarm();
    assert.equal(currentRules.length, 0);
    assert.equal(session.failedPolls, 0);
  } finally {
    Date.now = realNow;
  }
});

function fakeExtension({rules = [], tabs = [], token = "paired"} = {}) {
  const listeners = {};
  const event = name => ({addListener: listener => { listeners[name] = listener; }});
  const browser = {listeners, rules, writes: 0, redirected: [], token};
  globalThis.chrome = {
    runtime: {getManifest: () => manifest, getURL: path => `chrome-extension://fixture/${path}`, onMessage: event("message"), onInstalled: event("installed"), onStartup: event("startup")},
    storage: {local: {get: async () => ({token: browser.token}), set: async () => {}, remove: async () => { browser.token = undefined; }}},
    declarativeNetRequest: {
      getDynamicRules: async () => browser.rules,
      updateDynamicRules: async ({addRules}) => { browser.writes++; browser.rules = addRules; },
    },
    action: {setBadgeBackgroundColor: async () => {}, setBadgeText: async () => {}, setTitle: async () => {}},
    tabs: {query: async () => tabs, update: async id => { browser.redirected.push(id); }, onActivated: event("activated"), onUpdated: event("updated")},
    windows: {get: async () => ({focused: true}), onFocusChanged: event("focus")},
    idle: {queryState: async () => "active", onStateChanged: event("idle")},
    alarms: {onAlarm: event("alarm")},
  };
  browser.send = (message, page) => new Promise(resolve => {
    listeners.message(message, {url: `chrome-extension://fixture/${page}`, tab: {id: 1}}, resolve);
  });
  return browser;
}

const answer = body => async () => ({ok: true, status: 200, json: async () => body});
const NOT_RUNNING = "Grindset isn't running on this PC. Open it and try again.";

// What a browser may hand back: other key order, and unset fields spelled out.
function asReturned(rule) {
  return {
    condition: {...Object.fromEntries(Object.entries(rule.condition).reverse()), urlFilter: null, isUrlFilterCaseSensitive: false, initiatorDomains: [], tabIds: undefined},
    action: {redirect: {...rule.action.redirect, url: null, transform: {}}, type: rule.action.type},
    priority: rule.priority,
    id: rule.id,
  };
}

test("rules are written only when they differ from what the browser has", async () => {
  let blocked = [{domain: "youtube.com"}, {domain: "reddit.com"}];
  const tab = {id: 4, url: "https://youtube.com/"};
  const browser = fakeExtension({tabs: [tab]});
  globalThis.fetch = async () => ({ok: true, status: 200, json: async () => ({enabled: true, blocked})});
  await import(`./background.js?case=writes-${Date.now()}`);

  await browser.listeners.alarm();
  assert.equal(browser.writes, 1);
  browser.rules = browser.rules.map(asReturned).reverse();
  browser.redirected.length = 0;
  tab.url = "https://youtube.com/shorts/1";
  await browser.listeners.alarm();
  assert.equal(browser.writes, 1);
  assert.ok(browser.redirected.includes(4), "blocked tabs are still redirected");

  browser.rules = [];
  await browser.listeners.alarm();
  assert.equal(browser.writes, 2, "lost rules are restored");
  assert.equal(browser.rules.length, 2);

  blocked = [{domain: "youtube.com"}];
  await browser.listeners.alarm();
  assert.equal(browser.writes, 3);
  assert.equal(browser.rules.length, 1);
});

test("a page that stays because of unsaved text is not asked to leave every few seconds", async () => {
  const realNow = Date.now;
  let clock = 5_000_000;
  Date.now = () => clock;
  try {
    const page = {id: 4, url: "https://youtube.com/upload"};
    const tabs = [page];
    const browser = fakeExtension({tabs});
    globalThis.fetch = answer({enabled: true, blocked: [{domain: "youtube.com"}]});
    await import(`./background.js?case=unsaved-${realNow()}`);
    const asked = async () => {
      browser.redirected.length = 0;
      await browser.listeners.alarm();
      return browser.redirected.length;
    };
    assert.equal(await asked(), 1);
    clock += 25000;
    assert.equal(await asked(), 0, "time to save");
    clock += 6000;
    assert.equal(await asked(), 1, "then asked again");

    // Another page in the tab, or coming back to this one, gets no such time.
    page.url = "https://youtube.com/watch?v=1";
    assert.equal(await asked(), 1);
    page.url = "chrome-extension://fixture/blocked.html#youtube.com|https://youtube.com/watch?v=1";
    assert.equal(await asked(), 0);
    page.url = "https://youtube.com/watch?v=1";
    assert.equal(await asked(), 1);

    // Nor does a tab that could not be sent away at all, as while it is dragged.
    page.url = "https://youtube.com/feed";
    const update = chrome.tabs.update;
    chrome.tabs.update = async () => { throw new Error("Tabs cannot be edited right now"); };
    await asked();
    chrome.tabs.update = update;
    assert.equal(await asked(), 1);
  } finally {
    Date.now = realNow;
  }
});

test("a refused connection or a timeout is put in plain words on every page", async () => {
  const failures = [
    new TypeError("Failed to fetch"),
    new TypeError("NetworkError when attempting to fetch resource."),
    new DOMException("signal timed out", "TimeoutError"),
  ];
  const browser = fakeExtension();
  globalThis.fetch = answer({enabled: false});
  await import(`./background.js?case=plain-${Date.now()}`);
  for (const failure of failures) {
    for (const thrower of [async () => { throw failure; }, async () => ({ok: true, status: 200, json: async () => { throw failure; }})]) {
      globalThis.fetch = thrower;
      assert.equal((await browser.send({type: "pair", code: "123456"}, "setup.html")).error, NOT_RUNNING);
      assert.equal((await browser.send({type: "status", domain: "youtube.com"}, "popup.html")).error, NOT_RUNNING);
      assert.equal((await browser.send({type: "refresh", domain: "youtube.com"}, "blocked.html")).error, NOT_RUNNING);
      assert.equal((await browser.send({type: "pass", domain: "youtube.com", reason: "x"}, "blocked.html")).error, NOT_RUNNING);
    }
  }
});

test("other browser and JavaScript errors never reach a person", async () => {
  const browser = fakeExtension();
  globalThis.fetch = async () => ({ok: true, status: 200, json: async () => { throw new SyntaxError("Unexpected token < in JSON"); }});
  await import(`./background.js?case=internal-${Date.now()}`);
  const generic = "Something went wrong. Open Grindset and try again.";
  assert.equal((await browser.send({type: "pair", code: "123456"}, "setup.html")).error, generic);
  chrome.storage.local.get = async () => { throw new Error("IO error: .../LOCK: File currently in use."); };
  assert.equal((await browser.send({type: "status", domain: "youtube.com"}, "popup.html")).error, generic);
  assert.equal((await browser.send({type: "refresh", domain: "youtube.com"}, "blocked.html")).error, generic);

  chrome.storage.local.get = async () => ({token: "paired"});
  globalThis.fetch = async () => ({ok: false, status: 403, json: async () => ({})});
  assert.equal((await browser.send({type: "pair", code: "000000"}, "setup.html")).error, "Open Grindset and check the local connection or pairing code.");
  chrome.storage.local.get = async () => ({});
  assert.equal((await browser.send({type: "status", domain: "youtube.com"}, "popup.html")).error, "Pair this browser with Grindset first.");
});

test("the blocked page is told the site is open only once its rules are lifted", async () => {
  const realNow = Date.now;
  let clock = 3_000_000;
  Date.now = () => clock;
  try {
    const browser = fakeExtension();
    // The block ends ten seconds in, but only the app could lift its rule.
    const until = new Date(clock + 10000).toISOString();
    globalThis.fetch = answer({enabled: true, blocked: [{domain: "youtube.com", until}]});
    await import(`./background.js?case=open-${realNow()}`);
    const ask = domain => browser.send({type: "refresh", domain}, "blocked.html");
    assert.equal((await ask("youtube.com")).ok, true);

    globalThis.fetch = async () => { throw new TypeError("Failed to fetch"); };
    for (const wait of [0, 15000, 14000]) {
      clock += wait;
      const held = await ask("m.youtube.com");
      assert.deepEqual([held.ok, held.offline, held.open], [false, true, false]);
      assert.equal((await ask("example.com")).open, true, "no rule covers it");
    }
    clock += 2000;
    assert.equal((await ask("youtube.com")).open, true);
    assert.deepEqual(browser.rules, []);
  } finally {
    Date.now = realNow;
  }
});

test("a lost pairing lifts the rules, so the blocked page may open the site", async () => {
  const browser = fakeExtension();
  globalThis.fetch = answer({enabled: true, blocked: [{domain: "youtube.com"}]});
  await import(`./background.js?case=unpaired-${Date.now()}`);
  await browser.send({type: "refresh", domain: "youtube.com"}, "blocked.html");
  globalThis.fetch = async () => ({ok: false, status: 401, json: async () => ({})});
  const lost = await browser.send({type: "refresh", domain: "youtube.com"}, "blocked.html");
  assert.deepEqual(lost, {ok: false, error: "Pair this browser with Grindset again.", offline: false, open: true});
});

test("an answer to an old token does not remove the one paired meanwhile", async () => {
  const listeners = {};
  const event = name => ({addListener: listener => { listeners[name] = listener; }});
  let token = "old";
  let removed = 0;
  globalThis.chrome = {
    runtime: {getManifest: () => manifest, getURL: path => `chrome-extension://fixture/${path}`, onMessage: event("message"), onInstalled: event("installed"), onStartup: event("startup")},
    storage: {local: {get: async () => ({token}), remove: async () => { removed++; token = undefined; }}},
    declarativeNetRequest: {getDynamicRules: async () => [], updateDynamicRules: async () => {}},
    action: {setBadgeBackgroundColor: async () => {}, setBadgeText: async () => {}, setTitle: async () => {}, onClicked: event("clicked")},
    tabs: {query: async () => [], onActivated: event("activated"), onUpdated: event("updated")},
    windows: {onFocusChanged: event("focus")},
    idle: {queryState: async () => "active", onStateChanged: event("idle")},
    alarms: {onAlarm: event("alarm")},
  };
  const sent = [];
  globalThis.fetch = async (_url, options) => {
    sent.push(options.headers.Authorization);
    if (options.headers.Authorization === "Bearer old") {
      token = "new";
      return {ok: false, status: 401, json: async () => ({})};
    }
    return {ok: true, status: 200, json: async () => ({enabled: false})};
  };
  await import(`./background.js?case=token-race-${Date.now()}`);
  await listeners.alarm();
  assert.ok(sent.includes("Bearer old"));
  assert.equal(removed, 0);
  assert.equal(token, "new");
  await listeners.alarm();
  assert.equal(sent.at(-1), "Bearer new");

  globalThis.fetch = async () => ({ok: false, status: 401, json: async () => ({})});
  await listeners.alarm();
  assert.ok(removed > 0, "a refused current token is still removed");
  assert.equal(token, undefined);
});

function beatFixture() {
  beats.clear();
  const listeners = {};
  const event = name => ({addListener: listener => { listeners[name] = listener; }});
  const sent = [];
  const state = {
    tab: {id: 1, windowId: 10, active: true, url: "https://docs.example.com/paper.pdf"},
    focused: true, idle: "active", token: "paired", status: 200,
  };
  globalThis.chrome = {
    runtime: {getManifest: () => manifest, getURL: path => `chrome-extension://fixture/${path}`, onMessage: event("message"), onInstalled: event("installed"), onStartup: event("startup")},
    storage: {local: {get: async () => ({token: state.token}), set: async () => {}, remove: async () => { state.token = undefined; }}},
    declarativeNetRequest: {getDynamicRules: async () => [], updateDynamicRules: async () => {}},
    action: {setBadgeBackgroundColor: async () => {}, setBadgeText: async () => {}, setTitle: async () => {}},
    tabs: {query: async () => [state.tab], onActivated: event("activated"), onUpdated: event("updated")},
    windows: {get: async () => ({focused: state.focused}), onFocusChanged: event("focus")},
    idle: {queryState: async () => state.idle, onStateChanged: event("idle")},
    alarms: {onAlarm: event("alarm")},
  };
  globalThis.fetch = async (url, init = {}) => {
    if (new URL(url).pathname === "/v1/heartbeat") sent.push(JSON.parse(init.body));
    return {ok: state.status === 200, status: state.status, json: async () => ({enabled: false})};
  };
  return {listeners, sent, state};
}

test("a tab without heartbeat.js is reported every 5 seconds while in use", async () => {
  const {listeners, sent, state} = beatFixture();
  await import("./background.js?case=beats");
  assert.equal(beats.size, 0);
  for (const wakeUp of [
    () => listeners.activated(),
    () => listeners.focus(),
    () => listeners.alarm(),
    () => listeners.updated(1, {status: "complete"}, state.tab),
  ]) {
    beats.clear();
    await wakeUp();
    assert.deepEqual([...beats].map(beat => beat.delay), [5000]);
  }
  sent.length = 0;
  await nextBeat();
  await nextBeat();
  await nextBeat();
  assert.deepEqual(sent.map(beat => beat.domain), Array(3).fill("docs.example.com"));
  assert.ok(sent.every(beat => beat.focused && !beat.mediaPlaying));
  // A passing problem does not end them.
  state.status = 500;
  await nextBeat();
  state.status = 200;
  assert.equal(beats.size, 1);

  state.tab = {...state.tab, audible: true};
  await nextBeat();
  assert.equal(sent.at(-1).mediaPlaying, true);
});

test("those reports stop when the tab is not in use, and start again", async () => {
  const {listeners, state} = beatFixture();
  await import("./background.js?case=beats-stop");
  for (const change of [
    {focused: false},
    {idle: "idle"},
    {idle: "locked"},
    {tab: {...state.tab, url: "chrome://settings/"}},
  ]) {
    await listeners.activated();
    assert.equal(beats.size, 1);
    const before = {...state};
    Object.assign(state, change);
    await nextBeat();
    assert.equal(beats.size, 0, JSON.stringify(change));
    Object.assign(state, before);
  }
  // Someone who only watches is idle too.
  state.idle = "idle";
  state.tab.audible = true;
  await listeners.idle();
  assert.equal(beats.size, 1);
  // Losing the window ends them at once, without waiting for the next one.
  state.focused = false;
  await listeners.focus();
  assert.equal(beats.size, 0);

  state.focused = true;
  await listeners.focus();
  state.status = 401;
  await nextBeat();
  assert.equal(beats.size, 0);
  await listeners.alarm();
  assert.equal(beats.size, 0, "An unpaired browser does not report.");
});

test("a page that reports itself is not reported twice", async () => {
  const {listeners, sent, state} = beatFixture();
  await import("./background.js?case=beats-page");
  await listeners.activated();
  const heartbeat = tab => new Promise(reply => {
    listeners.message({type: "heartbeat", focused: true, mediaPlaying: true}, {tab, frameId: 0}, reply);
  });
  await heartbeat(state.tab);
  await heartbeat(state.tab);
  // Put off until after the page's own next heartbeat.
  assert.deepEqual([...beats].map(beat => beat.delay), [7500]);
  await heartbeat({id: 2, windowId: 10});
  assert.deepEqual([...beats].map(beat => beat.delay), [7500], "A tab in the background changes nothing.");
  // Once the page falls silent, what it last said about media is out of date.
  sent.length = 0;
  await nextBeat();
  assert.equal(sent.length, 1);
  assert.equal(sent[0].mediaPlaying, false);
  assert.deepEqual([...beats].map(beat => beat.delay), [5000]);
});

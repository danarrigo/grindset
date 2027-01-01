import {hostFromUrl, websiteHost, buildRules, restrictionForHost, badge, sameRules, rulesCover, NOT_RUNNING, MAX_DYNAMIC_RULES} from "./policy.js";

const base = "http://127.0.0.1:47831/v1";
const DISCONNECT_FAILURES = 3;
const DISCONNECT_GRACE_MS = 30000;
const LEAVE_AGAIN_MS = 30000;
const BEAT_MS = 5000;

function detectBrowser(nav = globalThis.navigator) {
  const ua = nav?.userAgent ?? "";
  if (ua.includes("Firefox/")) return "firefox";
  if (ua.includes("Edg/")) return "edge";
  if (ua.includes("OPR/")) return "opera";
  if (ua.includes("Brave") || nav?.brave || nav?.userAgentData?.brands?.some(b => /brave/i.test(b.brand))) return "brave";
  return "chrome";
}

const browser = detectBrowser();
let syncing;
let policyUpdate = Promise.resolve();
let failures;
let instanceId;
let nextBeat;
let lastMedia = {tabId: null, domain: null, playing: false};
// Tabs sent to the blocked page, and when. One with unsaved text asks its
// person first and stays when they say no, so it gets time to save.
const sentAway = new Map();

// Only errors made here carry words for people; the browser's own never reach them.
function plain(message, details) {
  return Object.assign(new Error(message), {plain: true, ...details});
}

function notRunning() {
  return plain(NOT_RUNNING, {offline: true});
}

function errorText(error) {
  return error?.plain ? error.message : "Something went wrong. Open Grindset and try again.";
}

async function getInstanceId() {
  if (instanceId) return instanceId;
  try {
    const stored = await chrome.storage.session?.get?.("instance");
    if (typeof stored?.instance === "string" && stored.instance) {
      instanceId = stored.instance;
      return instanceId;
    }
  } catch {}
  instanceId = crypto.randomUUID?.() ??
    [...crypto.getRandomValues(new Uint8Array(16))].map(b => b.toString(16).padStart(2, "0")).join("");
  try {
    await chrome.storage.session?.set?.({instance: instanceId});
  } catch {}
  return instanceId;
}

async function ensureInit() {
  try {
    await chrome.storage.local.setAccessLevel?.({accessLevel: "TRUSTED_CONTEXTS"});
  } catch {}
  try {
    const existing = await chrome.alarms.get?.("grindset");
    if (!existing) await chrome.alarms.create?.("grindset", {periodInMinutes: 0.5});
  } catch {}
}

async function request(path, body, paired = true, timeout = 4000) {
  const {token} = await chrome.storage.local.get("token");
  if (paired && !token) {
    throw plain("Pair this browser with Grindset first.", {unpaired: true});
  }
  let response;
  try {
    response = await fetch(base + path, {
      method: body === undefined ? "GET" : "POST",
      headers: {"Content-Type": "application/json", ...(paired ? {Authorization: `Bearer ${token}`} : {})},
      body: body === undefined ? undefined : JSON.stringify(body),
      cache: "no-store", signal: AbortSignal.timeout(timeout),
    });
  } catch {
    throw notRunning();
  }
  if (response.status === 401 && paired) {
    // Pairing again meanwhile stored a new token, which this answer is not about.
    const {token: current} = await chrome.storage.local.get("token");
    if (current === token) await chrome.storage.local.remove("token");
  }
  if (!response.ok) {
    const error = plain(response.status === 401 ? "Pair this browser with Grindset again." : "Open Grindset and check the local connection or pairing code.");
    if (response.status === 401) error.unpaired = true;
    error.status = response.status;
    if (response.status === 409) {
      const refusal = await response.json().catch(() => null);
      if (typeof refusal?.error === "string") error.message = refusal.error;
      error.unlockPause = refusal?.unlockPause === true;
    }
    throw error;
  }
  return response.json().catch(error => {
    throw error instanceof SyntaxError ? error : notRunning();
  });
}

function dynamicRuleLimit() {
  const limits = [
    MAX_DYNAMIC_RULES,
    chrome.declarativeNetRequest.MAX_NUMBER_OF_REGEX_RULES,
    chrome.declarativeNetRequest.MAX_NUMBER_OF_DYNAMIC_RULES,
    chrome.declarativeNetRequest.MAX_NUMBER_OF_DYNAMIC_AND_SESSION_RULES,
  ].filter(value => Number.isInteger(value) && value > 0);
  return Math.min(...limits);
}

function apply(config) {
  policyUpdate = policyUpdate.catch(() => {}).then(async () => {
    const previous = await chrome.declarativeNetRequest.getDynamicRules();
    const rules = buildRules(config, chrome.runtime.getURL("blocked.html"), Date.now(), dynamicRuleLimit());
    if (!sameRules(previous, rules)) {
      await chrome.declarativeNetRequest.updateDynamicRules({removeRuleIds: previous.map(rule => rule.id), addRules: rules});
    }
    const icon = badge(config);
    await chrome.action.setBadgeBackgroundColor({color: icon.color});
    await chrome.action.setBadgeText({text: icon.text});
    await chrome.action.setTitle({title: icon.title});
    if (config.enabled) {
      try {
        const tabs = await chrome.tabs.query({});
        const blockedUrl = chrome.runtime.getURL("blocked.html");
        for (const [id, sent] of sentAway) {
          if (!tabs.some(tab => tab?.id === id && tab.url === sent.url)) sentAway.delete(id);
        }
        for (const tab of tabs) {
          const domain = hostFromUrl(tab?.url);
          if (tab?.id == null || !restrictionForHost(config, domain)) continue;
          if (Date.now() - sentAway.get(tab.id)?.at < LEAVE_AGAIN_MS) continue;
          sentAway.set(tab.id, {url: tab.url, at: Date.now()});
          await chrome.tabs.update(tab.id, {url: `${blockedUrl}#${encodeURIComponent(domain)}|${tab.url}`}).catch(() => sentAway.delete(tab.id));
        }
      } catch {}
    }
  });
  return policyUpdate;
}

async function unavailable() {
  await apply({enabled: false});
  await chrome.action.setTitle({title: "Grindset - native app disconnected; blocking is unavailable"});
}

// Kept in session storage, so a restarted service worker keeps counting.
async function loadFailures() {
  if (failures) return failures;
  let stored;
  try {
    stored = await chrome.storage.session?.get?.(["failedPolls", "firstFailureAt"]);
  } catch {}
  failures ??= {
    failedPolls: Number.isInteger(stored?.failedPolls) ? stored.failedPolls : 0,
    firstFailureAt: Number.isFinite(stored?.firstFailureAt) ? stored.firstFailureAt : 0,
  };
  return failures;
}

async function saveFailures(failedPolls, firstFailureAt) {
  failures = {failedPolls, firstFailureAt};
  try {
    await chrome.storage.session?.set?.({failedPolls, firstFailureAt});
  } catch {}
}

async function noteRefreshFailure(error) {
  if (error?.unpaired) {
    await saveFailures(0, 0);
    await unavailable();
    return;
  }
  const now = Date.now();
  const {failedPolls, firstFailureAt} = await loadFailures();
  const first = failedPolls === 0 ? now : firstFailureAt;
  if (failedPolls + 1 >= DISCONNECT_FAILURES && now - first >= DISCONNECT_GRACE_MS) {
    await saveFailures(0, 0);
    await unavailable();
  } else {
    await saveFailures(failedPolls + 1, first);
  }
}

async function refresh() {
  if (syncing) return syncing;
  syncing = (async () => {
    const about = new URLSearchParams({browser, version: chrome.runtime.getManifest().version});
    let config;
    try {
      config = await request(`/rules?${about}`);
    } catch (error) {
      await noteRefreshFailure(error);
      throw error;
    }
    if ((await loadFailures()).failedPolls !== 0) await saveFailures(0, 0);
    await apply(config);
    return config;
  })().finally(() => { syncing = undefined; });
  return syncing;
}

// Tabs from before the extension was installed or updated, and PDF or media
// files, run no heartbeat.js. While one is in use, this reports in its place;
// a page that reports itself keeps putting this off.
function beatAfter(delay) {
  clearTimeout(nextBeat);
  nextBeat = delay && setTimeout(() => {
    nextBeat = undefined;
    lastMedia.playing = false;
    report().catch(() => {});
  }, delay);
}

async function sendHeartbeat(sender, message = {}) {
  let tab = null;
  let window = null;
  let state;
  try {
    [tab] = await chrome.tabs.query({active: true, lastFocusedWindow: true});
    if (tab) window = await chrome.windows.get(tab.windowId);
    state = await chrome.idle.queryState(180);
  } catch {
    return false;
  }
  const accepted = !sender?.tab || (sender.tab.id === tab?.id && sender.frameId === 0);
  if (!accepted) return false;
  if (sender?.tab && !window?.focused) return false;
  const domain = tab?.url ? hostFromUrl(tab.url) : null;
  const windowFocused = Boolean(window?.focused);
  const focused = Boolean(domain && windowFocused && state !== "locked" && message.focused !== false);
  let mediaPlaying;
  if (sender?.tab) {
    const playing = Boolean(focused && message.mediaPlaying === true);
    lastMedia = {tabId: tab?.id ?? null, domain, playing};
    mediaPlaying = Boolean(focused && (playing || tab?.audible));
  } else {
    const sameTab = tab?.id != null && lastMedia.tabId === tab.id && lastMedia.domain === domain;
    if (!sameTab) lastMedia = {tabId: tab?.id ?? null, domain, playing: false};
    mediaPlaying = Boolean(focused && (Boolean(tab?.audible) || (sameTab && lastMedia.playing)));
  }
  const inUse = focused && (state !== "idle" || mediaPlaying);
  beatAfter(inUse ? (sender?.tab ? 1.5 * BEAT_MS : BEAT_MS) : undefined);
  const instance = await getInstanceId();
  try {
    await request("/heartbeat", {browser, instance, domain: focused ? domain : null, focused, windowFocused, mediaPlaying});
  } catch (error) {
    if (error?.unpaired) beatAfter(undefined);
    throw error;
  }
  return true;
}

// A failed heartbeat still refreshes, so unpairing and disconnects are noticed.
async function report(sender, message) {
  let sent;
  try {
    sent = await sendHeartbeat(sender, message);
  } catch (error) {
    await refresh().catch(() => {});
    throw error;
  }
  if (sent) await refresh();
}

// What the popup shows. Only the host is sent, and asking is not using.
async function siteStatus(domain) {
  try {
    return {ok: true, status: await request("/site", {domain})};
  } catch (error) {
    if (error.status !== 404) throw error;
  }
  // An app from before the popup: the balance its rules carry, nothing more.
  const config = await refresh();
  return {ok: true, legacy: true, status: {enabled: config.enabled, ...(Number.isInteger(config.earnedLeft) ? {earned: {left: config.earnedLeft}} : {})}};
}

async function limitSite(message) {
  const domain = websiteHost(message.domain);
  if (!domain) throw plain("Open a website to limit it.");
  const rule = typeof message.rule === "string" ? message.rule : null;
  const status = await request("/limit", {domain, minutes: message.minutes, rule});
  await syncing?.catch(() => {});
  await refresh().catch(() => {});
  return {ok: true, status};
}

function popupFailure(error) {
  return {ok: false, error: errorText(error), unpaired: Boolean(error.unpaired), offline: Boolean(error.offline), unlockPause: Boolean(error.unlockPause)};
}

// After a failed refresh the rules stay for the grace period, and with them the block.
async function blockedPageRefresh(domain) {
  try {
    return {ok: true, config: await refresh()};
  } catch (error) {
    const open = await chrome.declarativeNetRequest.getDynamicRules().then(rules => !rulesCover(rules, websiteHost(domain)), () => false);
    return {ok: false, error: errorText(error), offline: Boolean(error.offline), open};
  }
}

chrome.runtime.onMessage.addListener((message, sender, reply) => {
  if (sender.url === chrome.runtime.getURL("popup.html") && (message.type === "status" || message.type === "limit")) {
    (message.type === "status" ? siteStatus(websiteHost(message.domain)) : limitSite(message)).then(reply, error => reply(popupFailure(error)));
    return true;
  }
  (async () => {
    if (message.type === "heartbeat" && sender.tab) { await report(sender, message); return {ok: true}; }
    if (message.type === "pair" && sender.url === chrome.runtime.getURL("setup.html")) {
      if (!/^\d{6}$/.test(message.code)) throw plain("Enter the six-digit code shown by Grindset.");
      const {token} = await request("/pair", {code: message.code}, false);
      await chrome.storage.local.set({token});
      await ensureInit();
      await syncing?.catch(() => {});
      await refresh();
      return {ok: true};
    }
    if (sender.url?.startsWith(chrome.runtime.getURL("blocked.html")) && message.type === "refresh") {
      return blockedPageRefresh(message.domain);
    }
    if (sender.url?.startsWith(chrome.runtime.getURL("blocked.html")) && message.type === "close" && sender.tab) {
      await chrome.tabs.remove(sender.tab.id);
      return {ok: true};
    }
    if (sender.url?.startsWith(chrome.runtime.getURL("blocked.html")) && message.type === "pass") {
      const verdict = await request("/pass", {domain: message.domain, reason: message.reason}, true, 35000);
      if (verdict.allow) {
        await syncing?.catch(() => {});
        await refresh();
      }
      return {ok: true, verdict};
    }
    throw plain("Unsupported Grindset request.");
  })().then(reply, error => reply({ok: false, error: errorText(error)}));
  return true;
});

async function wake() {
  await ensureInit();
  await refresh().catch(() => {});
}
ensureInit();
chrome.runtime.onInstalled.addListener(wake);
chrome.runtime.onStartup.addListener(wake);
chrome.alarms.onAlarm.addListener(async () => {
  await sendHeartbeat().catch(() => {});
  await refresh().catch(() => {});
});
chrome.tabs.onActivated.addListener(() => report().catch(() => {}));
chrome.tabs.onUpdated.addListener((_id, change, tab) => {
  if (!(change.url || change.status === "complete") || !tab?.active) return;
  return chrome.windows.get(tab.windowId).then(win => {
    if (win?.focused) return report();
  }).catch(() => {});
});
chrome.windows.onFocusChanged.addListener(() => report().catch(() => {}));
chrome.idle.onStateChanged.addListener(() => report().catch(() => {}));

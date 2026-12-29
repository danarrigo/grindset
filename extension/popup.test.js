import test from "node:test";
import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {popupView, pickerView, savedMessage, refusalMessage, siteOfTab, NEW_LIMIT_NOTE} from "./popup-view.js";

const manifest = JSON.parse(readFileSync(new URL("manifest.json", import.meta.url), "utf8"));
const blockedPage = "chrome-extension://fixture/blocked.html";
const ok = status => ({ok: true, status});

test("the toolbar icon opens the popup, and the badge stays", () => {
  assert.equal(manifest.action.default_popup, "popup.html");
  assert.ok(manifest.action.default_icon);
  assert.equal(manifest.options_page, "setup.html");
});

test("earned time shows the minutes left, and at zero how to earn one", () => {
  assert.deepEqual(popupView(ok({enabled: true, earned: {left: 12, nextIn: 3}}), null).earned, {text: "12 min left", hint: null});
  assert.deepEqual(popupView(ok({enabled: true, earned: {left: 0, nextIn: 5}}), null).earned, {text: "0 min left", hint: "Focus 5 more min to earn 1."});
  assert.equal(popupView(ok({enabled: true}), null).earned, null);
});

test("a site with no limit offers to limit it", () => {
  const view = popupView(ok({enabled: true, earned: {left: 12, nextIn: 3}, site: {name: "YouTube"}}), "youtube.com");
  assert.deepEqual(view.site, {name: "YouTube", state: "No limit", quiet: true, note: null, action: "limit", rule: null, minutes: null});
  assert.equal(view.message, null);
  const picker = pickerView(view.site);
  assert.equal(picker.label, "How long a day?");
  assert.deepEqual(picker.choices.map(c => [c.label, c.minutes, c.current]), [["15 min", 15, false], ["30 min", 30, false], ["1 hr", 60, false]]);
  assert.equal(picker.note, NEW_LIMIT_NOTE);
  assert.match(NEW_LIMIT_NOTE, /while you focus/);
  assert.match(NEW_LIMIT_NOTE, /earned time when earned time is on/);
  assert.match(NEW_LIMIT_NOTE, /all your devices/);
});

test("this site's own limit shows the time left and can be changed", () => {
  const limit = {rule: "r1", name: "YouTube", minutes: 30, left: 30, own: true};
  const view = popupView(ok({enabled: true, site: {name: "YouTube", limit}}), "youtube.com");
  assert.equal(view.site.state, "30 min left today");
  assert.equal(view.site.action, "change");
  assert.equal(view.site.rule, "r1");
  const picker = pickerView(view.site);
  assert.deepEqual(picker.choices.map(c => c.current), [false, true, false]);
  assert.equal(picker.note, null);
  assert.equal(popupView(ok({enabled: true, site: {name: "YouTube", limit: {...limit, left: 0}}}), "youtube.com").site.state, "Daily limit reached");
});

test("time left over an hour is written as hours and minutes", () => {
  const state = left => popupView(ok({enabled: true, site: {name: "YouTube", limit: {rule: "r1", name: "YouTube", minutes: 120, left, own: true}}}), "youtube.com").site.state;
  assert.equal(state(45), "45 min left today");
  assert.equal(state(60), "1 hr left today");
  assert.equal(state(90), "1 hr 30 min left today");
  assert.deepEqual(popupView(ok({enabled: true, earned: {left: 90, nextIn: 3}}), null).earned, {text: "90 min left", hint: null});
});

test("a limit shared with other apps names its rule and has no button", () => {
  const view = popupView(ok({enabled: true, site: {name: "Instagram", limit: {rule: "s", name: "Social media", minutes: 60, left: 18, own: false}}}), "instagram.com");
  assert.equal(view.site.state, "18 min left today");
  assert.equal(view.site.action, null);
  assert.equal(view.site.note, "Limited by Social media. Change it in Grindset.");
});

test("not paired, app closed, tracking off and an older app each say so", () => {
  assert.deepEqual(popupView({ok: false, unpaired: true}, "youtube.com").message, {title: "Pair with Grindset", text: "Open Settings in the Windows app and choose Pair next to Browser extension.", pair: true});
  assert.equal(popupView({ok: false, offline: true}, "youtube.com").message.text, "Grindset isn't running on this PC. Open it and try again.");
  const off = popupView(ok({enabled: false}), "youtube.com");
  assert.equal(off.message.text, "Tracking is off in Grindset, so nothing is blocked.");
  assert.equal(off.site, null);
  const old = popupView({ok: true, legacy: true, status: {enabled: true, earned: {left: 0}}}, "youtube.com");
  assert.deepEqual(old.earned, {text: "0 min left", hint: null});
  assert.equal(old.site, null);
  assert.equal(old.message.text, "Update Grindset on this PC to limit sites from here.");
});

test("pages that are not websites have no site part; the blocked page is its site", () => {
  assert.equal(siteOfTab("chrome://newtab/", blockedPage), null);
  assert.equal(siteOfTab("about:preferences", blockedPage), null);
  assert.equal(siteOfTab(undefined, blockedPage), null);
  assert.equal(siteOfTab("https://www.youtube.com/watch?v=x", blockedPage), "youtube.com");
  assert.equal(siteOfTab(`${blockedPage}#youtube.com|https://youtube.com/watch?v=x`, blockedPage), "youtube.com");
  assert.equal(popupView(ok({enabled: true, earned: {left: 4, nextIn: 1}}), null).site, null);
});

test("a rule with a weekend limit asks and confirms for the days it changes", () => {
  const limit = {rule: "r1", name: "YouTube", minutes: 120, left: 100, own: true, days: "weekends"};
  const weekend = popupView(ok({enabled: true, site: {name: "YouTube", limit}}), "youtube.com").site;
  assert.deepEqual(weekend, {name: "YouTube", state: "1 hr 40 min left today", quiet: false, note: null, action: "change", rule: "r1", minutes: 120, days: "weekends"});
  const picker = pickerView(weekend);
  assert.equal(picker.label, "How long a day on weekends?");
  assert.deepEqual(picker.choices.map(c => c.current), [false, false, false]);
  assert.equal(savedMessage("YouTube", 60, weekend.days), "YouTube is limited to 1 hr a day on weekends.");

  const weekday = popupView(ok({enabled: true, site: {name: "YouTube", limit: {...limit, minutes: 30, left: 10, days: "weekdays"}}}), "youtube.com").site;
  assert.equal(weekday.days, "weekdays");
  assert.equal(weekday.state, "10 min left today");
  assert.equal(pickerView(weekday).label, "How long a day on weekdays?");
  assert.deepEqual(pickerView(weekday).choices.map(c => c.current), [false, true, false]);
  assert.equal(savedMessage("YouTube", 15, weekday.days), "YouTube is limited to 15 min a day on weekdays.");
});

test("without a weekend limit, or with an unknown answer, the texts stay as they were", () => {
  const limit = {rule: "r1", name: "YouTube", minutes: 30, left: 30, own: true};
  for (const days of [undefined, null, "mondays", 7]) {
    const site = popupView(ok({enabled: true, site: {name: "YouTube", limit: {...limit, ...(days === undefined ? {} : {days})}}}), "youtube.com").site;
    assert.equal("days" in site, false, String(days));
    assert.equal(pickerView(site).label, "How long a day?");
    assert.equal(savedMessage("YouTube", 60, site.days), "YouTube is limited to 1 hr a day.");
  }
  // A limit shared with other apps keeps its note and offers no change.
  const shared = popupView(ok({enabled: true, site: {name: "Instagram", limit: {rule: "s", name: "Social media", minutes: 120, left: 18, own: false, days: "weekends"}}}), "instagram.com").site;
  assert.equal(shared.action, null);
  assert.equal(shared.note, "Limited by Social media. Change it in Grindset.");
});

test("saving and refusals are put in words", () => {
  assert.equal(savedMessage("YouTube", 60), "YouTube is limited to 1 hr a day.");
  assert.equal(savedMessage("example.com", 15), "example.com is limited to 15 min a day.");
  assert.equal(refusalMessage({ok: false, error: "Strict mode: you can't loosen a rule during your focus session."}), "Strict mode: you can't loosen a rule during your focus session.");
  assert.equal(refusalMessage({ok: false, error: "x", unlockPause: true}), "Change this in Grindset. It asks for a reason first.");
});

function fakeBrowser(respond) {
  const listeners = {};
  const event = name => ({addListener: listener => { listeners[name] = listener; }});
  const asked = [];
  let ruleUpdates = 0;
  globalThis.chrome = {
    runtime: {getManifest: () => manifest, getURL: path => `chrome-extension://fixture/${path}`, onMessage: event("message"), onInstalled: event("installed"), onStartup: event("startup")},
    storage: {local: {get: async () => ({token: "paired"}), remove: async () => {}}},
    declarativeNetRequest: {getDynamicRules: async () => [], updateDynamicRules: async () => { ruleUpdates++; }},
    action: {setBadgeBackgroundColor: async () => {}, setBadgeText: async () => {}, setTitle: async () => {}},
    tabs: {query: async () => [], onActivated: event("activated"), onUpdated: event("updated")},
    windows: {onFocusChanged: event("focus")},
    idle: {onStateChanged: event("idle")},
    alarms: {onAlarm: event("alarm")},
  };
  globalThis.fetch = async (url, init) => {
    const path = new URL(url).pathname;
    asked.push({path, body: init.body === undefined ? undefined : JSON.parse(init.body)});
    return respond(path);
  };
  const send = (message, url = "chrome-extension://fixture/popup.html") => new Promise(resolve => {
    listeners.message(message, {url}, resolve);
  });
  return {asked, send, updates: () => ruleUpdates};
}

const reply = (status, body) => ({ok: status < 300, status, json: async () => body});

test("the popup asks about the host only, and an older app still gives earned time", async () => {
  let site = reply(200, {enabled: true, site: {name: "YouTube"}});
  const browser = fakeBrowser(path => path === "/v1/site" ? site : reply(200, {enabled: true, earnedLeft: 7, blocked: []}));
  await import(`./background.js?popup=${Date.now()}`);
  assert.deepEqual(await browser.send({type: "status", domain: "youtube.com"}), {ok: true, status: {enabled: true, site: {name: "YouTube"}}});
  assert.deepEqual(browser.asked.at(-1), {path: "/v1/site", body: {domain: "youtube.com"}});
  await browser.send({type: "status", domain: "https://youtube.com/watch?v=secret"});
  assert.deepEqual(browser.asked.at(-1).body, {domain: null});

  site = reply(404, {error: "Unknown browser request."});
  assert.deepEqual(await browser.send({type: "status", domain: "youtube.com"}), {ok: true, legacy: true, status: {enabled: true, earned: {left: 7}}});

  site = reply(401, {error: "Pair the extension with Grindset first."});
  const unpaired = await browser.send({type: "status", domain: "youtube.com"});
  assert.equal(unpaired.unpaired, true);

  // Only the popup may ask.
  const before = browser.asked.length;
  const foreign = await browser.send({type: "limit", domain: "youtube.com", minutes: 15, rule: null}, "chrome-extension://fixture/blocked.html");
  assert.equal(foreign.ok, false);
  assert.equal(browser.asked.length, before);
});

test("a saved limit applies at once, and a refusal keeps the app's words", async () => {
  let limit = reply(200, {enabled: true, site: {name: "YouTube", limit: {rule: "r", name: "YouTube", minutes: 30, left: 30, own: true}}});
  let blocked = [];
  const browser = fakeBrowser(path => path === "/v1/limit" ? limit : reply(200, {enabled: true, blocked}));
  await import(`./background.js?limit=${Date.now()}`);
  await browser.send({type: "status", domain: "youtube.com"});
  blocked = [{domain: "youtube.com"}];
  const before = browser.updates();
  const saved = await browser.send({type: "limit", domain: "youtube.com", minutes: 30, rule: null});
  assert.equal(saved.ok, true);
  assert.equal(saved.status.site.limit.minutes, 30);
  assert.deepEqual(browser.asked.find(a => a.path === "/v1/limit").body, {domain: "youtube.com", minutes: 30, rule: null});
  assert.equal(browser.asked.at(-1).path, "/v1/rules");
  assert.ok(browser.updates() > before);

  limit = reply(409, {error: "Strict mode: you can't loosen a rule during your focus session."});
  const strict = await browser.send({type: "limit", domain: "youtube.com", minutes: 60, rule: "r"});
  assert.equal(refusalMessage(strict), "Strict mode: you can't loosen a rule during your focus session.");
  limit = reply(409, {error: "Change this in Grindset. It asks for a reason first.", unlockPause: true});
  assert.equal((await browser.send({type: "limit", domain: "youtube.com", minutes: 60, rule: "r"})).unlockPause, true);

  globalThis.fetch = async () => { throw new TypeError("Failed to fetch"); };
  assert.equal(refusalMessage(await browser.send({type: "limit", domain: "youtube.com", minutes: 60, rule: "r"})), "Grindset isn't running on this PC. Open it and try again.");
});

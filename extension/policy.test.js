import test from "node:test";
import assert from "node:assert/strict";
import {websiteHost, hostFromUrl, buildRules, restrictionForHost, blockedTarget, badge, MAX_DYNAMIC_RULES, sameRules, rulesCover} from "./policy.js";

test("only host identifiers leave URL parsing", () => {
  assert.equal(hostFromUrl("https://www.Example.com/private/path?secret=value#fragment"), "example.com");
  assert.equal(websiteHost("https://example.com/private"), null);
  assert.equal(websiteHost("example.com/path"), null);
  assert.equal(websiteHost("example.com?query"), null);
  assert.equal(websiteHost("example..com"), null);
  assert.equal(hostFromUrl("chrome://settings"), null);
  assert.equal(hostFromUrl("file:///private.txt"), null);
});

test("blocking uses domain conditions and has no way around it", () => {
  // An old app's "allowed" list is ignored: there is no temporary override.
  const rules = buildRules({enabled: true, blocked: [{domain: "example.com"}, {domain: "another.com"}], allowed: ["example.com"]}, "chrome-extension://fixture/blocked.html");
  assert.equal(rules.length, 2);
  assert.ok(rules.every(rule => rule.action.type === "redirect"));
  assert.deepEqual(rules.map(rule => rule.condition.requestDomains[0]), ["another.com", "example.com"]);
});

test("an already-open subdomain is restricted without matching an unrelated suffix", () => {
  const config = {enabled: true, blocked: [{domain: "example.com", reason: "Focus"}]};
  assert.equal(restrictionForHost(config, "m.example.com")?.reason, "Focus");
  assert.equal(restrictionForHost(config, "example.com.evil.test"), null);
  assert.equal(restrictionForHost({...config, allowed: ["example.com"]}, "m.example.com")?.reason, "Focus");
});

test("disconnecting or disabling tracking clears all website rules", () => {
  assert.deepEqual(buildRules({enabled: false, blocked: [{domain: "example.com"}], allowed: ["example.com"]}, "unused"), []);
});

test("the blocked page goes back only to the blocked site's address", () => {
  const [rule] = buildRules({enabled: true, blocked: [{domain: "youtube.com"}]}, "chrome-extension://fixture/blocked.html");
  assert.equal(rule.action.redirect.regexSubstitution, "chrome-extension://fixture/blocked.html#youtube.com|\\0");
  assert.deepEqual(blockedTarget("youtube.com|https://www.youtube.com/watch?v=abc#t=1"), {domain: "youtube.com", back: "https://www.youtube.com/watch?v=abc#t=1"});
  assert.deepEqual(blockedTarget("m.youtube.com"), {domain: "m.youtube.com", back: "https://m.youtube.com/"});
  assert.equal(blockedTarget("youtube.com|https://evil.test/").back, "https://youtube.com/");
  assert.equal(blockedTarget("youtube.com|javascript:alert(1)").back, "https://youtube.com/");
});

// Source: "there should be like something showing how much earned minutes
// already"; the captain chose the browser's toolbar icon among its places.
test("the toolbar badge shows the earned minutes in grey, and an AI pass keeps its green countdown", () => {
  const now = Date.parse("2026-11-10T10:00:00Z");
  const config = {enabled: true, blocked: [], passes: [], earnedLeft: 12};
  assert.deepEqual(badge(config, now), {text: "12m", color: "#55555b", title: "Grindset - 12 min of earned time left"});
  assert.deepEqual(badge({...config, earnedLeft: 0}, now), {text: "0m", color: "#55555b", title: "Grindset - no earned time left"});
  const passes = [{domain: "youtube.com", until: "2026-11-10T10:04:30Z"}];
  assert.deepEqual(badge({...config, passes}, now), {text: "5m", color: "#30d158", title: "Grindset - paired"});
  assert.equal(badge({...config, passes: [{domain: "youtube.com", until: "2026-11-10T09:59:00Z"}]}, now).text, "12m");
  // No blocking rule, or an app from before the balance: nothing to show.
  assert.equal(badge({enabled: true}, now).text, "");
  assert.equal(badge({...config, enabled: false}, now).text, "OFF");
});

test("active AI passes unblock matching hosts and subdomains in both rules and open tabs", () => {
  const now = Date.parse("2026-11-10T10:00:00Z");
  const active = "2026-11-10T10:05:00Z";
  const expired = "2026-11-10T09:59:00Z";
  const config = {
    enabled: true,
    blocked: [{domain: "google.com", reason: "Focus"}, {domain: "youtube.com", reason: "Focus"}],
    passes: [
      {domain: "docs.google.com", until: active},
      {domain: "youtube.com", until: active},
      {domain: "expired.google.com", until: expired},
    ],
  };
  assert.equal(restrictionForHost(config, "docs.google.com", now), null);
  assert.equal(restrictionForHost(config, "sub.docs.google.com", now), null);
  assert.equal(restrictionForHost(config, "youtube.com", now), null);
  assert.equal(restrictionForHost(config, "mail.google.com", now)?.reason, "Focus");
  assert.equal(restrictionForHost(config, "expired.google.com", now)?.reason, "Focus");

  const rules = buildRules(config, "chrome-extension://fixture/blocked.html", now);
  assert.equal(rules.length, 1);
  assert.deepEqual(rules[0].condition.requestDomains, ["google.com"]);
  assert.deepEqual(rules[0].condition.excludedRequestDomains, ["docs.google.com"]);
});

test("malformed percent-encoding in blocked page hash does not throw", () => {
  assert.deepEqual(blockedTarget("%E0%A4%A|https://youtube.com/"), {domain: null, back: null});
  assert.deepEqual(blockedTarget("youtube.com|https://youtube.com/%E0%A4%A"), {domain: "youtube.com", back: "https://youtube.com/%E0%A4%A"});
});

test("blocking rules cover both main_frame and sub_frame iframes", () => {
  const rules = buildRules({enabled: true, blocked: [{domain: "youtube.com"}]}, "chrome-extension://fixture/blocked.html");
  assert.equal(rules.length, 1);
  assert.deepEqual(rules[0].condition.resourceTypes, ["main_frame", "sub_frame"]);
});

test("buildRules caps dynamic rules at the configured browser limit", () => {
  const blocked = Array.from({length: MAX_DYNAMIC_RULES + 50}, (_, i) => ({domain: `site${i}.example.com`}));
  const defaultCapped = buildRules({enabled: true, blocked}, "chrome-extension://fixture/blocked.html");
  assert.equal(defaultCapped.length, MAX_DYNAMIC_RULES);
  const customCapped = buildRules({enabled: true, blocked}, "chrome-extension://fixture/blocked.html", Date.now(), 5);
  assert.equal(customCapped.length, 5);
});

test("rules compare by content, and cover a host unless a pass excludes it", () => {
  const rules = buildRules({enabled: true, blocked: [{domain: "youtube.com"}], passes: [{domain: "music.youtube.com"}]}, "chrome-extension://fixture/blocked.html");
  assert.ok(sameRules(rules.map(rule => ({...rule, extra: null})), rules));
  assert.ok(!sameRules([{...rules[0], condition: {...rules[0].condition, urlFilter: "a"}}], rules));
  assert.ok(!sameRules([{...rules[0], id: 2}], rules));
  assert.ok(rulesCover(rules, "youtube.com"));
  assert.ok(rulesCover(rules, "m.youtube.com"));
  assert.ok(!rulesCover(rules, "music.youtube.com"));
  assert.ok(!rulesCover(rules, "notyoutube.com"));
  assert.ok(!rulesCover(rules, null));
});

test("www. is dropped only when a domain with a dot remains", () => {
  assert.equal(websiteHost("www.com"), "www.com");
  assert.equal(websiteHost("WWW.com."), "www.com");
  assert.equal(websiteHost("www.youtube.com"), "youtube.com");
  assert.equal(websiteHost("www.co.uk"), "co.uk");
  assert.equal(websiteHost("www.www.com"), "www.com");
  const config = {enabled: true, blocked: [{domain: "www.com"}]};
  assert.equal(restrictionForHost(config, "youtube.com"), null);
  assert.equal(restrictionForHost(config, "www.youtube.com"), null);
  assert.equal(restrictionForHost(config, "www.com")?.domain, "www.com");
});

import test from "node:test";
import assert from "node:assert/strict";

function page(answers, hash = "#youtube.com|https://youtube.com/watch?v=1") {
  const elements = {};
  const element = () => ({
    textContent: "", hidden: false, disabled: false, value: "", style: {},
    listeners: {},
    classList: {toggle() {}},
    setAttribute() {},
    focus() {},
    addEventListener(type, listener) { this.listeners[type] = listener; },
  });
  const replaced = [];
  const sent = [];
  globalThis.document = {
    title: "",
    querySelector: selector => (elements[selector.slice(1)] ??= element()),
  };
  globalThis.location = {
    hash,
    replace: url => replaced.push(url),
  };
  globalThis.chrome = {
    runtime: {
      sendMessage: async message => {
        sent.push(message);
        if (message.type !== "refresh") return {ok: true};
        return answers.shift();
      },
    },
  };
  return {$: id => (elements[id] ??= element()), replaced, sent};
}

async function load(tag, every = () => {}) {
  const interval = globalThis.setInterval;
  globalThis.setInterval = run => { every(run); return 0; };
  try {
    await import(`./blocked.js?case=${tag}-${Date.now()}`);
  } finally {
    globalThis.setInterval = interval;
  }
  await new Promise(resolve => setTimeout(resolve, 10));
}

const blocking = {ok: true, config: {enabled: true, blocked: [{domain: "youtube.com", reason: "Focus session in progress"}]}};

test("nothing is drawn before the first answer, so the block never seems over", async () => {
  let answer;
  const pending = new Promise(resolve => { answer = resolve; });
  const {$} = page([pending]);
  await load("first");
  assert.equal($("reason").textContent, "");
  assert.notEqual($("back").textContent, "Open the site");
  answer(blocking);
  await new Promise(resolve => setTimeout(resolve, 10));
  assert.equal($("reason").textContent, "Focus session in progress");
  assert.equal($("back").textContent, "Back to work");
});

const unreachable = open => ({ok: false, error: "Grindset isn't running on this PC. Open it and try again.", offline: true, open});

test("once the rules are lifted without Grindset, the button opens the site", async () => {
  const {$, replaced, sent} = page([unreachable(true)]);
  await load("unavailable");
  assert.equal($("status").textContent, "Grindset isn't running on this PC, so nothing is blocked. Open it to turn your rules back on.");
  assert.equal($("back").textContent, "Open the site");
  assert.deepEqual(sent[0], {type: "refresh", domain: "youtube.com"});
  $("back").listeners.click();
  assert.deepEqual(replaced, ["https://youtube.com/watch?v=1"]);
  assert.ok(!sent.some(message => message.type === "close"));
});

test("once Grindset is closed, the page no longer says the site is blocked", async () => {
  const until = new Date(Date.now() + 3600000).toISOString();
  const from = new Date(Date.now() - 3600000).toISOString();
  const rule = {domain: "youtube.com", reason: "Lock hours", label: "Lock hours", from, until};
  const config = {enabled: true, askAi: true, blocked: [rule]};
  let refresh;
  const {$} = page([{ok: true, config}, unreachable(false), unreachable(true), {ok: true, config}]);
  await load("closed", run => { refresh = run; });
  assert.match($("title").textContent, /^Not now/);
  assert.equal($("span").hidden, false);
  assert.equal($("need").hidden, false);
  const next = async () => { refresh(); await new Promise(resolve => setTimeout(resolve, 10)); };
  await next();
  assert.match($("title").textContent, /^Not now/, "still blocked for a moment");
  await next();
  assert.equal($("title").textContent, "Grindset\nis closed.");
  for (const id of ["span", "reason", "need", "ask"]) assert.equal($(id).hidden, true, id);
  await next();
  assert.match($("title").textContent, /^Not now/, "back with Grindset");
  assert.equal($("span").hidden, false);
});

test("while the rules still hold without Grindset, the button does not offer the site", async () => {
  const {$, replaced, sent} = page([unreachable(false)]);
  await load("grace");
  assert.equal($("status").textContent, "Grindset isn't running on this PC. This site opens again shortly. Open Grindset to keep your rules on.");
  assert.equal($("back").textContent, "Back to work");
  $("back").listeners.click();
  assert.deepEqual(replaced, []);
  assert.ok(sent.some(message => message.type === "close"));
});

test("a failed question to the AI never shows the browser's own words", async () => {
  const {$} = page([{ok: true, config: {...blocking.config, askAi: true}}]);
  await load("ask");
  globalThis.chrome.runtime.sendMessage = async () => { throw new Error("Could not establish connection. Receiving end does not exist."); };
  $("why").value = "Lecture";
  await $("ask").listeners.submit({preventDefault() {}});
  assert.equal($("verdict").textContent, "Could not ask. Try again.");
});

test("while the block holds, the button goes back to work", async () => {
  const {$, replaced, sent} = page([blocking]);
  await load("holding");
  assert.equal($("back").textContent, "Back to work");
  $("back").listeners.click();
  assert.deepEqual(replaced, []);
  assert.ok(sent.some(message => message.type === "close"));
});

test("a pass for the subdomain that was opened ends the block there", async () => {
  const passes = [{domain: "music.youtube.com", until: new Date(Date.now() + 600000).toISOString()}];
  const config = {...blocking.config, passes};
  const {$, replaced} = page([{ok: true, config}], "#youtube.com|https://music.youtube.com/watch?v=1");
  await load("subdomain-pass");
  assert.equal($("back").textContent, "Open the site");
  $("back").listeners.click();
  assert.deepEqual(replaced, ["https://music.youtube.com/watch?v=1"]);

  const other = page([{ok: true, config}], "#youtube.com|https://m.youtube.com/");
  await load("other-subdomain");
  assert.equal(other.$("back").textContent, "Back to work", "the pass is not for this subdomain");
});

test("a rule for the subdomain that was opened still blocks it", async () => {
  const config = {enabled: true, blocked: [{domain: "music.youtube.com", reason: "Daily budget reached"}]};
  const {$} = page([{ok: true, config}], "#youtube.com|https://music.youtube.com/");
  await load("subdomain-rule");
  assert.equal($("reason").textContent, "Daily budget reached");
  assert.equal($("back").textContent, "Back to work");
});

test("without a page to go back to, the rule's own site decides", async () => {
  const {$} = page([blocking], "#youtube.com");
  await load("no-page");
  assert.equal($("reason").textContent, "Focus session in progress");
});

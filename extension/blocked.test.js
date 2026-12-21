import test from "node:test";
import assert from "node:assert/strict";

function page(answers) {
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
    hash: "#youtube.com|https://youtube.com/watch?v=1",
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

async function load(tag) {
  const interval = globalThis.setInterval;
  globalThis.setInterval = () => 0;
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

test("when Grindset can't be reached, the button opens the site", async () => {
  const {$, replaced, sent} = page([{ok: false, error: "Open Grindset and check the local connection or pairing code."}]);
  await load("unavailable");
  assert.equal($("status").textContent, "Open Grindset and check the local connection or pairing code.");
  assert.equal($("back").textContent, "Open the site");
  $("back").listeners.click();
  assert.deepEqual(replaced, ["https://youtube.com/watch?v=1"]);
  assert.ok(!sent.some(message => message.type === "close"));
});

test("while the block holds, the button goes back to work", async () => {
  const {$, replaced, sent} = page([blocking]);
  await load("holding");
  assert.equal($("back").textContent, "Back to work");
  $("back").listeners.click();
  assert.deepEqual(replaced, []);
  assert.ok(sent.some(message => message.type === "close"));
});

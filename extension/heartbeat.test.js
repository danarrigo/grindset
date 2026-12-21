import test from "node:test";
import assert from "node:assert/strict";

test("a visible page counts even while the address bar or DevTools has focus", async () => {
  const sent = [];
  globalThis.document = {
    visibilityState: "visible",
    hasFocus: () => false,
    querySelectorAll: () => [],
    addEventListener() {},
  };
  globalThis.window = {addEventListener() {}};
  globalThis.chrome = {runtime: {sendMessage: async message => { sent.push(message); }}};
  const load = async tag => {
    const interval = globalThis.setInterval;
    globalThis.setInterval = () => 0;
    try {
      await import(`./heartbeat.js?case=${tag}-${Date.now()}`);
    } finally {
      globalThis.setInterval = interval;
    }
  };
  await load("visible");
  assert.deepEqual(sent, [{type: "heartbeat", focused: true, mediaPlaying: false}]);

  document.visibilityState = "hidden";
  await load("hidden");
  assert.deepEqual(sent.at(-1), {type: "heartbeat", focused: false, mediaPlaying: false});
});

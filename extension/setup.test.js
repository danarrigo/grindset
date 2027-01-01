import test from "node:test";
import assert from "node:assert/strict";

const ASK = "Allow access to websites so Grindset can see which site is open and block it.";
const ORIGINS = ["<all_urls>", "http://127.0.0.1:47831/*"];

let loads = 0;
async function submit(permissions) {
  const elements = {};
  const element = () => ({
    textContent: "", disabled: false, value: "123456", listeners: {},
    addEventListener(type, listener) { this.listeners[type] = listener; },
  });
  const calls = [];
  globalThis.document = {querySelector: selector => (elements[selector] ??= element())};
  globalThis.chrome = {
    permissions: Object.fromEntries(Object.entries(permissions).map(([name, answer]) => [name, options => {
      calls.push({name, options});
      return answer();
    }])),
    runtime: {
      getManifest: () => ({host_permissions: ORIGINS}),
      sendMessage: async message => {
        calls.push({name: "send", message});
        return {ok: true};
      },
    },
  };
  await import(`./setup.js?case=${++loads}`);
  const done = elements["#pair"].listeners.submit({preventDefault() {}});
  const during = calls.map(call => call.name);
  await done;
  return {calls, during, status: elements["#status"].textContent, button: elements.button};
}

const yes = async () => true;
const no = async () => false;
const fails = async () => { throw new Error("not allowed here"); };
const sent = result => result.calls.some(call => call.name === "send");

test("access is asked for within the click, then the browser pairs", async () => {
  const result = await submit({request: yes, contains: no});
  assert.deepEqual(result.during, ["request"]);
  assert.deepEqual(result.calls[0].options, {origins: ORIGINS});
  assert.ok(sent(result));
  assert.match(result.status, /^Paired\./);
});

test("refused access does not pair", async () => {
  const result = await submit({request: no, contains: yes});
  assert.equal(result.status, ASK);
  assert.ok(!sent(result));
  assert.equal(result.button.disabled, false);
});

test("a failed request pairs when the access is already there", async () => {
  const result = await submit({request: fails, contains: yes});
  assert.deepEqual(result.calls.find(call => call.name === "contains").options, {origins: ORIGINS});
  assert.ok(sent(result));
  assert.match(result.status, /^Paired\./);
});

test("a failed request without the access asks for it", async () => {
  const result = await submit({request: fails, contains: no});
  assert.equal(result.status, ASK);
  assert.ok(!sent(result));
});

test("when the check fails too, it asks for access", async () => {
  const result = await submit({request: fails, contains: fails});
  assert.equal(result.status, ASK);
  assert.ok(!sent(result));
  assert.equal(result.button.disabled, false);
});

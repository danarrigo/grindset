import {blockedTarget, hostFromUrl, restrictionForHost} from "./policy.js";
const {domain, back} = blockedTarget(location.hash.slice(1));
const $ = id => document.querySelector(`#${id}`);
let entry;
let asking = false;
let passed = false;

function update() {
  $("send").disabled = !$("why").value.trim() || asking;
  $("send").textContent = asking ? "Asking AI…" : "Ask AI";
}
update();
$("why").addEventListener("input", update);
$("need").addEventListener("click", () => { $("need").hidden = true; $("ask").hidden = false; $("why").focus(); });
// Once the block is over, the same button opens the site instead.
let ended = false;
$("back").addEventListener("click", () => ended && back ? location.replace(back) : chrome.runtime.sendMessage({type: "close"}));

$("ask").addEventListener("submit", async event => {
  event.preventDefault();
  asking = true; $("verdict").textContent = ""; update();
  try {
    const result = await chrome.runtime.sendMessage({type: "pass", domain: entry.domain, reason: $("why").value.trim()});
    if (!result.ok) { $("verdict").textContent = result.error; return; }
    if (result.verdict.allow) return opened(result.verdict.minutes, result.verdict.message);
    $("verdict").textContent = result.verdict.message || "Not this time.";
  } catch { $("verdict").textContent = "Could not ask. Try again."; }
  finally { asking = false; update(); }
});

// Says how long before going there.
function opened(minutes, message) {
  passed = true;
  const until = new Date(Date.now() + minutes * 60000).toLocaleTimeString([], {hour: "numeric", minute: "2-digit"});
  for (const id of ["ask", "need", "span"]) $(id).hidden = true;
  $("title").textContent = `Open for\n${minutes} min.`;
  $("reason").hidden = false;
  $("reason").textContent = `Until ${until}. ${message ?? ""}`.trim();
  $("back").textContent = "Opening…";
  $("back").disabled = true;
  clearInterval(refreshing);
  if (back) setTimeout(() => location.replace(back), 2500);
}

function minutesLeft(until) {
  const minutes = Math.floor((until - Date.now()) / 60000);
  if (minutes < 1) return "Under a minute";
  if (minutes < 60) return `${minutes} min`;
  return minutes % 60 ? `${Math.floor(minutes / 60)} hr ${minutes % 60} min` : `${minutes / 60} hr`;
}

function draw() {
  const name = entry?.name ?? domain ?? "this site";
  $("title").textContent = `Not now,\n${name}.`;
  $("title").classList.toggle("long", name.length > 14);
  document.title = `Not now, ${name} - Grindset`;
  const until = entry?.until ? Date.parse(entry.until) : NaN;
  const from = entry?.from ? Date.parse(entry.from) : NaN;
  $("span").hidden = !entry?.label || Number.isNaN(until);
  $("reason").hidden = !$("span").hidden;
  if (!$("span").hidden) {
    const total = until - from;
    const part = Number.isNaN(from) || total <= 0 ? 1 : Math.min(Math.max((Date.now() - from) / total, 0), 1);
    $("done").style.flexGrow = part;
    $("rest").style.flexGrow = 1 - part;
    $("bar").classList.toggle("whole", part <= 0.001 || part >= 0.999);
    $("bar").setAttribute("aria-label", `${Math.round(part * 100)} percent through`);
    $("label").textContent = entry.label;
    $("detail").textContent = Number.isNaN(from) ? "Opens again tomorrow" : `${minutesLeft(until)} left · ends ${new Date(until).toLocaleTimeString([], {hour: "numeric", minute: "2-digit"})}`;
  }
  $("reason").textContent = entry?.reason ?? "The block has ended. You can open the site again.";
}

async function refresh() {
  if (passed) return;
  const result = await chrome.runtime.sendMessage({type: "refresh", domain: hostFromUrl(back)});
  if (passed) return;
  if (!result.ok) {
    // The button opens the site only once the browser's rules let it through.
    ended = Boolean(back && result.open);
    if (result.offline && result.open) {
      // Nothing is blocked now, so "Not now" and the time left no longer hold.
      $("title").textContent = "Grindset\nis closed.";
      $("title").classList.toggle("long", false);
      document.title = "Grindset is closed";
      for (const id of ["span", "reason", "need", "ask"]) $(id).hidden = true;
    }
    $("status").textContent = !result.offline ? result.error : result.open
      ? "Grindset isn't running on this PC, so nothing is blocked. Open it to turn your rules back on."
      : "Grindset isn't running on this PC. This site opens again shortly. Open Grindset to keep your rules on.";
    $("back").textContent = ended ? "Open the site" : "Back to work";
    return;
  }
  $("status").textContent = "";
  // The page it was going to decides: a rule or a pass can be for a subdomain.
  entry = restrictionForHost(result.config, hostFromUrl(back) ?? domain);
  const canAsk = Boolean(entry && result.config.askAi);
  if (!canAsk) { $("need").hidden = true; $("ask").hidden = true; }
  else if ($("ask").hidden) $("need").hidden = false;
  ended = !entry && Boolean(back);
  $("back").textContent = ended ? "Open the site" : "Back to work";
  draw();
}
const refreshing = setInterval(() => refresh().catch(() => {}), 2000);
refresh().catch(() => {});

import {blockedTarget, restrictionForHost} from "./policy.js";
const {domain, back} = blockedTarget(location.hash.slice(1));
const $ = id => document.querySelector(`#${id}`);
let entry;
let asking = false;

function update() {
  $("send").disabled = !$("why").value.trim() || asking;
  $("send").textContent = asking ? "Asking AI…" : "Ask AI";
}
update();
$("why").addEventListener("input", update);
$("need").addEventListener("click", () => { $("need").hidden = true; $("ask").hidden = false; $("why").focus(); });
// Once the block is over, the same button opens the site instead.
let ended = false;
$("back").addEventListener("click", () => ended ? location.replace(back) : chrome.runtime.sendMessage({type: "close"}));

$("ask").addEventListener("submit", async event => {
  event.preventDefault();
  asking = true; $("verdict").textContent = ""; update();
  try {
    const result = await chrome.runtime.sendMessage({type: "pass", domain: entry.domain, reason: $("why").value.trim()});
    if (!result.ok) throw new Error(result.error);
    if (result.verdict.allow) return opened(result.verdict.minutes, result.verdict.message);
    $("verdict").textContent = result.verdict.message || "Not this time.";
  } catch (error) { $("verdict").textContent = error.message; }
  finally { asking = false; update(); }
});

// Says how long before going there.
function opened(minutes, message) {
  const until = new Date(Date.now() + minutes * 60000).toLocaleTimeString([], {hour: "numeric", minute: "2-digit"});
  for (const id of ["ask", "need", "earned", "spend", "span"]) $(id).hidden = true;
  $("title").textContent = `Open for\n${minutes} min.`;
  $("reason").hidden = false;
  $("reason").textContent = `Until ${until}. ${message ?? ""}`.trim();
  $("back").textContent = "Opening…";
  $("back").disabled = true;
  clearInterval(refreshing);
  setTimeout(() => location.replace(back), 2500);
}

// Time focus earned: pick how long, and the site opens for it.
let earned = 0;
let spending = false;
$("earned").addEventListener("click", () => {
  $("earned").hidden = true;
  $("spend").hidden = false;
  $("spend-hint").textContent = `You earned ${earned} min today by focusing. Open it for:`;
  const left = earned;
  $("choices").replaceChildren(...[...[5, 10, 15, 30].filter(m => m < left), Math.min(left, 30)].map(minutes => {
    const button = document.createElement("button");
    button.type = "button";
    button.textContent = `${minutes} min`;
    button.addEventListener("click", () => spend(minutes));
    return button;
  }));
  $("choices").firstChild?.focus();
});

async function spend(minutes) {
  if (spending) return;
  spending = true; $("spent").textContent = "";
  for (const button of $("choices").children) button.disabled = true;
  try {
    const result = await chrome.runtime.sendMessage({type: "spend", domain: entry.domain, minutes});
    if (!result.ok) throw new Error(result.error);
    if (result.result.ok) return opened(minutes, "Earned by focusing.");
    $("spent").textContent = result.result.message;
  } catch (error) { $("spent").textContent = error.message; }
  finally { spending = false; for (const button of $("choices").children) button.disabled = false; }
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
    const part = Number.isNaN(from) ? 1 : Math.min(Math.max((Date.now() - from) / (until - from), 0), 1);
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
  const result = await chrome.runtime.sendMessage({type: "refresh"});
  if (!result.ok) { $("status").textContent = result.error; return; }
  $("status").textContent = "";
  entry = restrictionForHost(result.config, domain);
  earned = entry ? result.config.earned ?? 0 : 0;
  $("earned").textContent = `Use earned time · ${earned} min`;
  if (!earned) { $("earned").hidden = true; $("spend").hidden = true; }
  else if ($("spend").hidden) $("earned").hidden = false;
  const canAsk = Boolean(entry && result.config.askAi);
  if (!canAsk) { $("need").hidden = true; $("ask").hidden = true; }
  else if ($("ask").hidden) $("need").hidden = false;
  ended = !entry;
  $("back").textContent = ended ? "Open the site" : "Back to work";
  draw();
}
const refreshing = setInterval(() => refresh().catch(() => {}), 2000);
draw();
refresh().catch(() => {});

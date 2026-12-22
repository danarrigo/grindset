import {popupView, pickerView, savedMessage, refusalMessage, siteOfTab} from "./popup-view.js";
const $ = id => document.querySelector(`#${id}`);
let domain = null;
let site = null;
let saving = false;

function settings(event) {
  event?.preventDefault();
  chrome.runtime.openOptionsPage();
  window.close();
}
$("settings").addEventListener("click", settings);
$("pair").addEventListener("click", settings);

function draw(view) {
  $("earned").hidden = !view.earned;
  if (view.earned) {
    $("earnedLeft").textContent = view.earned.text;
    $("earnedHint").hidden = !view.earned.hint;
    $("earnedHint").textContent = view.earned.hint ?? "";
  }
  site = view.site;
  $("site").hidden = !site;
  if (site) {
    $("siteName").textContent = site.name;
    $("siteState").textContent = site.state;
    $("siteState").classList.toggle("quiet", site.quiet);
    $("siteNote").hidden = !site.note;
    $("siteNote").textContent = site.note ?? "";
    $("limit").hidden = site.action !== "limit";
    $("change").hidden = site.action !== "change";
    $("change").setAttribute("aria-label", `Change the daily limit on ${site.name}`);
    $("picker").hidden = true;
  }
  $("message").hidden = !view.message;
  if (view.message) {
    $("messageTitle").hidden = !view.message.title;
    $("messageTitle").textContent = view.message.title ?? "";
    $("messageText").textContent = view.message.text;
    $("pair").hidden = !view.message.pair;
  }
  $("divider").hidden = !(view.earned && (site || view.message));
  document.querySelector("main").removeAttribute("aria-busy");
}

function pick() {
  const picker = pickerView(site);
  $("limit").hidden = true;
  $("change").hidden = true;
  $("pickerLabel").textContent = picker.label;
  $("pickerNote").hidden = !picker.note;
  $("pickerNote").textContent = picker.note ?? "";
  $("choices").replaceChildren(...picker.choices.map(choice => {
    const button = document.createElement("button");
    button.type = "button";
    button.textContent = choice.label;
    button.setAttribute("aria-pressed", String(choice.current));
    button.addEventListener("click", () => save(choice.minutes));
    return button;
  }));
  $("picker").hidden = false;
  $("choices").firstElementChild.focus();
}
$("limit").addEventListener("click", pick);
$("change").addEventListener("click", pick);

async function save(minutes) {
  if (saving || !site) return;
  saving = true;
  const name = site.name;
  const days = site.action === "change" ? site.days : undefined;
  for (const button of $("choices").children) button.disabled = true;
  let result;
  try {
    result = await chrome.runtime.sendMessage({type: "limit", domain, minutes, rule: site.rule});
  } catch {
    result = {ok: false, offline: true};
  }
  saving = false;
  if (result?.ok) {
    draw(popupView(result, domain));
    $("status").classList.remove("error");
    $("status").textContent = savedMessage(name, minutes, days);
    (site?.action === "change" ? $("change") : $("settings")).focus();
  } else {
    $("status").classList.add("error");
    $("status").textContent = refusalMessage(result);
    await load();
    ($("limit").hidden ? $("change").hidden ? $("settings") : $("change") : $("limit")).focus();
  }
}

async function load() {
  let result;
  try {
    result = await chrome.runtime.sendMessage({type: "status", domain});
  } catch {
    result = {ok: false, offline: true};
  }
  draw(popupView(result, domain));
}

async function start() {
  try {
    const [tab] = await chrome.tabs.query({active: true, currentWindow: true});
    domain = siteOfTab(tab?.url, chrome.runtime.getURL("blocked.html"));
  } catch {
    domain = null;
  }
  await load();
}
start();

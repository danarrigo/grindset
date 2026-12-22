import {blockedTarget, hostFromUrl, websiteHost} from "./policy.js";

export const LIMIT_CHOICES = [
  {minutes: 15, label: "15 min"},
  {minutes: 30, label: "30 min"},
  {minutes: 60, label: "1 hr"},
];

export const NEW_LIMIT_NOTE = "It also blocks the site while you focus, needs earned time when earned time is on, and applies on all your devices.";

/** The site a tab shows: its host, or the blocked one on Grindset's own page. */
export function siteOfTab(url, blockedPage) {
  if (typeof url !== "string") return null;
  if (blockedPage && url.startsWith(blockedPage)) {
    const hash = url.indexOf("#");
    return hash < 0 ? null : blockedTarget(url.slice(hash + 1)).domain;
  }
  return hostFromUrl(url);
}

function minutesText(minutes) {
  return minutes % 60 === 0 ? `${minutes / 60} hr` : `${minutes} min`;
}

function leftText(minutes) {
  if (minutes < 60) return `${minutes} min`;
  return minutes % 60 === 0 ? `${minutes / 60} hr` : `${Math.floor(minutes / 60)} hr ${minutes % 60} min`;
}

function earnedView(earned) {
  if (!earned || !Number.isInteger(earned.left)) return null;
  const left = Math.max(0, earned.left);
  return {
    text: `${left} min left`,
    hint: left === 0 && Number.isInteger(earned.nextIn) ? `Focus ${earned.nextIn} more min to earn 1.` : null,
  };
}

function siteView(site) {
  const name = typeof site.name === "string" && site.name ? site.name : "This site";
  const limit = site.limit;
  if (!limit) return {name, state: "No limit", quiet: true, note: null, action: "limit", rule: null, minutes: null};
  const state = limit.left > 0 ? `${leftText(limit.left)} left today` : "Daily limit reached";
  const days = limit.days === "weekends" || limit.days === "weekdays" ? {days: limit.days} : {};
  if (limit.own) return {name, state, quiet: false, note: null, action: "change", rule: limit.rule, minutes: limit.minutes, ...days};
  return {name, state, quiet: false, note: `Limited by ${limit.name}. Change it in Grindset.`, action: null, rule: null, minutes: null};
}

/** What the popup shows for the background's answer about [domain]. */
export function popupView(result, domain) {
  const view = {earned: null, site: null, message: null};
  if (!result?.ok) {
    if (result?.unpaired) view.message = {title: "Pair with Grindset", text: "Open Settings in the Windows app and choose Pair browser extension.", pair: true};
    else if (result?.offline) view.message = {title: null, text: "Open Grindset on this PC.", pair: false};
    else view.message = {title: null, text: result?.error || "Open Grindset on this PC.", pair: false};
    return view;
  }
  const status = result.status ?? {};
  view.earned = earnedView(status.earned);
  if (result.legacy) {
    view.message = {title: null, text: "Update Grindset on this PC to limit sites from here.", pair: false};
  } else if (!status.enabled) {
    view.message = {title: null, text: "Tracking is off in Grindset, so nothing is blocked.", pair: false};
  } else if (websiteHost(domain) && status.site) {
    view.site = siteView(status.site);
  }
  return view;
}

/** The time picker for a new limit or for changing this site's own one. */
export function pickerView(site) {
  return {
    label: site.action === "change" && site.days ? `How long a day on ${site.days}?` : "How long a day?",
    choices: LIMIT_CHOICES.map(choice => ({...choice, current: site.action === "change" && choice.minutes === site.minutes})),
    note: site.action === "limit" ? NEW_LIMIT_NOTE : null,
  };
}

/** What a screen reader hears once a limit is saved. [days] is "weekends" or "weekdays" when only those days changed. */
export function savedMessage(name, minutes, days) {
  const on = days === "weekends" || days === "weekdays" ? ` on ${days}` : "";
  return `${name} is limited to ${minutesText(minutes)} a day${on}.`;
}

/** Why a limit was not saved, in the app's words where it gave some. */
export function refusalMessage(result) {
  if (result?.unlockPause) return "Change this in Grindset. It asks for a reason first.";
  if (result?.offline) return "Open Grindset on this PC.";
  return result?.error || "Could not save the limit. Try again in Grindset.";
}

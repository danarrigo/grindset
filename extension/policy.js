export function websiteHost(value) {
  if (typeof value !== "string") return null;
  let host = value.toLowerCase().replace(/\.$/, "").replace(/^www\./, "");
  if (!host || host.length > 253) return null;
  return host.split(".").every(part => /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(part)) ? host : null;
}

export function hostFromUrl(value) {
  try {
    const url = new URL(value);
    return ["http:", "https:"].includes(url.protocol) ? websiteHost(url.hostname) : null;
  } catch { return null; }
}

export function restrictionForHost(config, value) {
  const host = websiteHost(value);
  const matches = domain => { const root = websiteHost(domain); return root && (host === root || host?.endsWith(`.${root}`)); };
  if (!config.enabled || !host) return null;
  return (config.blocked ?? []).find(entry => matches(entry.domain)) ?? null;
}

export function buildRules(config, blockedPage) {
  if (!config.enabled) return [];
  const blocked = [...new Set((config.blocked ?? []).map(entry => websiteHost(entry.domain)).filter(Boolean))].sort();
  let id = 1;
  return [
    // The blocked page keeps the address, to go back to if an AI allows a few minutes.
    ...blocked.map(domain => ({id: id++, priority: 1, action: {type: "redirect", redirect: {regexSubstitution: `${blockedPage}#${encodeURIComponent(domain)}|\\0`}}, condition: {regexFilter: "^https?://.*$", requestDomains: [domain], resourceTypes: ["main_frame"]}})),
  ];
}

/** The blocked page's hash: the site, then the address it was going to. */
export function blockedTarget(hash) {
  const split = hash.indexOf("|");
  const domain = websiteHost(decodeURIComponent(split < 0 ? hash : hash.slice(0, split)));
  const wanted = split < 0 ? null : hash.slice(split + 1);
  // Only ever back to the blocked site itself.
  const same = domain && restrictionForHost({enabled: true, blocked: [{domain}]}, hostFromUrl(wanted));
  return {domain, back: same ? wanted : domain ? `https://${domain}/` : null};
}

/** The toolbar icon: its badge and hover text for the app's [config]. */
export function badge(config, now = Date.now()) {
  if (!config.enabled) return {text: "OFF", color: "#8e8e93", title: "Grindset - tracking is off"};
  // An AI-opened site counts down on the icon: minutes left of the first to end.
  const ends = (config.passes ?? []).map(pass => Date.parse(pass.until)).filter(until => until > now).sort((a, b) => a - b);
  if (ends.length) return {text: `${Math.max(1, Math.ceil((ends[0] - now) / 60000))}m`, color: "#30d158", title: "Grindset - paired"};
  // An app that sends no balance has no rule that blocks, or predates it.
  const left = config.earnedLeft;
  if (!Number.isInteger(left)) return {text: "", color: "#8e8e93", title: "Grindset - paired"};
  return {text: `${left}m`, color: "#55555b", title: `Grindset - ${left > 0 ? `${left} min of earned time left` : "no earned time left"}`};
}

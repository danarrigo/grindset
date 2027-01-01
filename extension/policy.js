export function websiteHost(value) {
  if (typeof value !== "string") return null;
  let host = value.toLowerCase().replace(/\.$/, "").replace(/^www\.(?=.*\.)/, "");
  if (!host || host.length > 253) return null;
  return host.split(".").every(part => /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(part)) ? host : null;
}

export function hostFromUrl(value) {
  try {
    const url = new URL(value);
    return ["http:", "https:"].includes(url.protocol) ? websiteHost(url.hostname) : null;
  } catch { return null; }
}

function activePasses(config, now = Date.now()) {
  return [...new Set((config.passes ?? [])
    .filter(pass => !pass.until || Date.parse(pass.until) > now)
    .map(pass => websiteHost(pass.domain))
    .filter(Boolean))].sort();
}

export function restrictionForHost(config, value, now = Date.now()) {
  const host = websiteHost(value);
  const matches = domain => { const root = websiteHost(domain); return root && (host === root || host?.endsWith(`.${root}`)); };
  if (!config.enabled || !host) return null;
  if (activePasses(config, now).some(matches)) return null;
  return (config.blocked ?? []).find(entry => matches(entry.domain)) ?? null;
}

export const NOT_RUNNING = "Grindset isn't running on this PC. Open it and try again.";

export const MAX_DYNAMIC_RULES = 1000;

export function buildRules(config, blockedPage, now = Date.now(), maxRules = MAX_DYNAMIC_RULES) {
  if (!config.enabled) return [];
  const limit = Number.isInteger(maxRules) && maxRules >= 0 ? maxRules : MAX_DYNAMIC_RULES;
  const passes = activePasses(config, now);
  const blocked = [...new Set((config.blocked ?? []).map(entry => websiteHost(entry.domain)).filter(Boolean))].sort();
  let id = 1;
  const rules = [];
  for (const domain of blocked) {
    if (rules.length >= limit) break;
    if (passes.some(pass => domain === pass || domain.endsWith(`.${pass}`))) continue;
    const excluded = passes.filter(pass => pass.endsWith(`.${domain}`));
    const condition = {
      regexFilter: "^https?://.*$",
      requestDomains: [domain],
      ...(excluded.length ? {excludedRequestDomains: excluded} : {}),
      resourceTypes: ["main_frame", "sub_frame"],
    };
    rules.push({id: id++, priority: 1, action: {type: "redirect", redirect: {regexSubstitution: `${blockedPage}#${encodeURIComponent(domain)}|\\0`}}, condition});
  }
  return rules;
}

// A browser may hand a rule back with its keys reordered and unset fields added.
function canonical(value) {
  if (Array.isArray(value)) return value.map(canonical);
  if (!value || typeof value !== "object") return value;
  const entries = Object.keys(value).sort().map(key => [key, canonical(value[key])])
    .filter(([key, item]) => item != null && !(typeof item === "object" && Object.keys(item).length === 0) && !(key === "isUrlFilterCaseSensitive" && item === false));
  return Object.fromEntries(entries);
}

export function sameRules(current, wanted) {
  const text = rules => JSON.stringify(canonical([...rules].sort((a, b) => a.id - b.id)));
  return text(current) === text(wanted);
}

/** Whether the browser's [rules] still redirect [host]. */
export function rulesCover(rules, host) {
  const covers = domain => host === domain || host?.endsWith(`.${domain}`);
  return rules.some(({condition}) => condition.requestDomains?.some(covers) && !condition.excludedRequestDomains?.some(covers));
}

/** The blocked page's hash: the site, then the address it was going to. */
export function blockedTarget(hash) {
  const split = hash.indexOf("|");
  let rawDomain;
  try {
    rawDomain = decodeURIComponent(split < 0 ? hash : hash.slice(0, split));
  } catch {
    return {domain: null, back: null};
  }
  const domain = websiteHost(rawDomain);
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

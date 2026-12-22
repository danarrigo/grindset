import 'activity.dart';
import 'service_catalog.dart';

/// The rule the Activity page's Limit button and the rule editor make for
/// [host] with a daily limit of [minutes]: the whole service when it is
/// known, otherwise just the host.
ActivityRule siteLimitRule(String id, String host, int minutes) {
  final source = 'web:$host';
  final service = serviceFor(source);
  return ActivityRule(
    id: id,
    name: service?.name ?? host,
    sources: {...?service?.sources, source}.where(syncableSource),
    dailyMinutes: minutes,
  );
}

/// Rules with a daily limit that cover [host].
List<ActivityRule> siteLimits(Iterable<ActivityRule> rules, String host) => [
  for (final rule in rules)
    if (rule.dailyMinutes != null &&
        rule.sources.any((source) => matchesSource(source, 'web:$host')))
      rule,
];

/// Whether [rule] covers nothing but [host]'s service, so changing it from
/// the browser changes no other app or site.
bool limitsOnlySite(ActivityRule rule, String host) {
  final source = 'web:$host';
  final service = serviceFor(source);
  return rule.sources.every(
    (s) =>
        matchesSource(s, source) ||
        (service != null && service.sources.contains(s)),
  );
}

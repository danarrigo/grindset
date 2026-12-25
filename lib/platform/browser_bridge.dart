import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../core/activity.dart';
import '../data/local_store.dart';
import 'app_updates.dart';

class BrowserObservation {
  const BrowserObservation({
    required this.source,
    required this.observedAt,
    required this.mediaPlaying,
  });
  final String source;
  final DateTime observedAt;
  final bool mediaPlaying;
}

/// Why a limit set from the browser was not saved. Its message is for people.
class SiteLimitRefused implements Exception {
  const SiteLimitRefused(this.message, {this.unlockPause = false});
  final String message;

  /// The app asks for a reason first, which only the app itself can do.
  final bool unlockPause;
  @override
  String toString() => message;
}

/// A paired, loopback-only bridge. Its wire format has hosts, never URLs/titles.
class BrowserBridge {
  BrowserBridge({
    required this.store,
    required this.now,
    required this.trackingEnabled,
    required this.restrictions,
    this.askForPass,
    this.siteStatus,
    this.limitSite,
  });
  final LocalStore store;
  final DateTime Function() now;
  final bool Function() trackingEnabled;
  final Map<String, Object> Function() restrictions;

  /// Asks an AI for a few minutes on a blocked site, with a reason.
  final Future<({bool allow, String message, int? minutes})> Function(
    String host,
    String reason,
  )?
  askForPass;

  /// The earned minutes, and the daily limit on a site when one is given.
  final Map<String, Object> Function(String? host)? siteStatus;

  /// Sets a daily limit on a site: a new rule when [rule] is null, otherwise
  /// that rule's limit. Throws [SiteLimitRefused].
  final Future<Map<String, Object>> Function(
    String host,
    int minutes, {
    String? rule,
  })?
  limitSite;

  HttpServer? _server;
  final _requests = <Future<void>>{};
  final _random = Random.secure();
  String _token = '';

  /// Every browser that loads the extension from the same folder sends the
  /// same origin, so each origin keeps a token per pairing, oldest first.
  final _tokens = <String, List<String>>{};
  static const _maxTokensPerOrigin = 10;
  String? _pairing;
  DateTime? _pairingUntil;
  int _attempts = 0;
  final _observations = <String, BrowserObservation>{};
  final _observationOrigins = <String, String?>{};
  final _lastHeartbeat = <String, DateTime>{};

  static bool _sameSecret(String a, String b) {
    final left = utf8.encode(a);
    final right = utf8.encode(b);
    var diff = left.length ^ right.length;
    final len = left.length < right.length ? left.length : right.length;
    for (var i = 0; i < len; i++) {
      diff |= left[i] ^ right[i];
    }
    return diff == 0;
  }

  /// Chrome/Edge extension IDs, or a Firefox-based browser's per-install UUID.
  static final _extensionOrigin = RegExp(
    r'^(chrome-extension://[a-p]{32}|moz-extension://[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})$',
  );

  /// The browser an extension reports, and its Windows app.
  static const _browsers = {
    'chrome': 'windows:chrome.exe',
    'edge': 'windows:msedge.exe',
    'brave': 'windows:brave.exe',
    'opera': 'windows:opera.exe',
    'firefox': 'windows:firefox.exe',
  };

  /// Firefox-based browsers look identical to the extension, so a "firefox"
  /// heartbeat counts while any of them is in front.
  static const _geckoBrowsers = {
    'windows:firefox.exe',
    'windows:zen.exe',
    'windows:librewolf.exe',
    'windows:floorp.exe',
    'windows:waterfox.exe',
  };

  /// When each browser and extension version last asked for the rules.
  final _extensions = <({String? browser, String? version}), DateTime>{};

  /// Paired extensions heard from lately that are older than [app]. A null
  /// version is an extension from before it said which it is.
  List<({String? browser, String? version})> extensionsOlderThan(
    String app,
  ) => [
    for (final MapEntry(key: extension, value: seen) in _extensions.entries)
      // The extension asks at least every 30 seconds while its browser runs.
      if (now().difference(seen) <= const Duration(seconds: 75) &&
          (extension.version == null ||
              isOlderVersion(extension.version!, app)))
        extension,
  ];

  /// What the rules request says about the extension. Anything unreadable
  /// is left out rather than refused: the rules must still arrive.
  void _noteExtension(Map<String, String> query) {
    final browser = _browsers.containsKey(query['browser'])
        ? query['browser']
        : null;
    var version = query['version'];
    if (version != null && !_extensionVersion.hasMatch(version)) {
      version = null;
    }
    _extensions[(browser: browser, version: version)] = now();
  }

  static final _extensionVersion = RegExp(
    r'^(0|[1-9]\d{0,8})(\.(0|[1-9]\d{0,8})){2}$',
  );

  int get port => _server!.port;
  bool get isListening => _server != null;
  DateTime? lastPolicyRequestAt;

  Future<void> start({int port = 47831}) async {
    if (_server != null) {
      throw StateError('The browser bridge is already running.');
    }
    _token = await store.setting('browser_pair_token') ?? _newToken();
    await store.saveSetting('browser_pair_token', _token);
    _tokens.clear();
    final savedTokens = await store.setting('browser_pair_tokens');
    if (savedTokens != null) {
      try {
        for (final entry in (jsonDecode(savedTokens) as Map).entries) {
          if (entry.key is! String ||
              !_extensionOrigin.hasMatch(entry.key as String)) {
            continue;
          }
          // Up to 1.14.0 an origin had one token, saved as a string.
          final saved = switch (entry.value) {
            final List<dynamic> tokens => tokens,
            final token => [token],
          };
          final tokens = saved.whereType<String>().toList();
          if (tokens.isNotEmpty) _tokens[entry.key as String] = tokens;
        }
      } on Object {
        // Ignore corrupt token map; legacy token remains usable.
      }
    }
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    _server!.listen((request) {
      late final Future<void> pending;
      pending = _handle(request)
          .catchError((Object error) {
            // A disconnected peer must not terminate the collector. Bodies are never logged.
          })
          .whenComplete(() => _requests.remove(pending));
      _requests.add(pending);
      unawaited(pending);
    });
  }

  String _newToken() =>
      base64Url.encode(List.generate(32, (_) => _random.nextInt(256)));

  String beginPairing() {
    _pairing = _random.nextInt(1000000).toString().padLeft(6, '0');
    _pairingUntil = now().add(const Duration(minutes: 5));
    _attempts = 0;
    return _pairing!;
  }

  Future<void> disconnect() async {
    _token = _newToken();
    _tokens.clear();
    await store.saveSetting('browser_pair_token', _token);
    await store.saveSetting('browser_pair_tokens', '{}');
    _pairing = null;
    _observations.clear();
    _observationOrigins.clear();
    _lastHeartbeat.clear();
    _extensions.clear();
    lastPolicyRequestAt = null;
  }

  bool _authorized(String? authHeader, String? origin) {
    if (authHeader == null || !authHeader.startsWith('Bearer ')) return false;
    final candidate = authHeader.substring(7);
    if (candidate.isEmpty) return false;
    if (origin != null) {
      final bound = _tokens[origin];
      if (bound != null) {
        return bound.any((token) => _sameSecret(candidate, token));
      }
      return _sameSecret(candidate, _token);
    }
    for (final token in _tokens.values.expand((tokens) => tokens)) {
      if (_sameSecret(candidate, token)) return true;
    }
    return _sameSecret(candidate, _token);
  }

  /// When the extension in this browser last reported, even without a page
  /// open. Switching to a browser makes a running extension report at once.
  DateTime? lastHeartbeat(String foregroundSource) =>
      _lastHeartbeat[_extensionSource(foregroundSource)];

  /// Whether the extension can tell Grindset it runs in this browser.
  static bool supports(String foregroundSource) =>
      _extensionSource(foregroundSource) != null;

  static String? _extensionSource(String foregroundSource) {
    final source = foregroundSource.toLowerCase();
    if (_geckoBrowsers.contains(source)) return _browsers['firefox'];
    return _browsers.values.contains(source) ? source : null;
  }

  BrowserObservation? observationFor(String foregroundSource) {
    if (!trackingEnabled()) return null;
    final value =
        _observations[_geckoBrowsers.contains(foregroundSource)
            ? _browsers['firefox']
            : foregroundSource];
    if (value == null ||
        now().difference(value.observedAt) > const Duration(seconds: 12) ||
        value.observedAt.isAfter(now())) {
      return null;
    }
    return value;
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    final bytes = <int>[];
    await for (final chunk in request) {
      if (bytes.length + chunk.length > 4096) {
        throw const FormatException('Request too large.');
      }
      bytes.addAll(chunk);
    }
    final body = jsonDecode(utf8.decode(bytes));
    if (body is! Map<String, dynamic>) {
      throw const FormatException('Expected an object.');
    }
    return body;
  }

  void _reply(HttpRequest request, int status, Object value) {
    request.response.statusCode = status;
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode(value));
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      final origin = request.headers.value('origin');
      // Privileged extension GETs can omit Origin. Only this read-only route
      // permits that omission, and it still requires the bearer token below.
      final originlessRulesRead =
          origin == null &&
          request.method == 'GET' &&
          request.uri.path == '/v1/rules';
      if (!originlessRulesRead &&
          (origin == null || !_extensionOrigin.hasMatch(origin))) {
        _reply(request, 403, {'error': 'Browser extension origin required.'});
        return;
      }
      if (origin != null) {
        request.response.headers.set('Access-Control-Allow-Origin', origin);
      }
      request.response.headers.set('Cache-Control', 'no-store');
      if (request.method == 'OPTIONS') {
        request.response.headers.set(
          'Access-Control-Allow-Methods',
          'GET,POST,OPTIONS',
        );
        request.response.headers.set(
          'Access-Control-Allow-Headers',
          'Authorization,Content-Type',
        );
        request.response.statusCode = 204;
        return;
      }
      if (request.uri.path == '/v1/pair' && request.method == 'POST') {
        final body = await _body(request);
        final code = body['code'];
        if (_pairing == null ||
            _pairingUntil == null ||
            !now().isBefore(_pairingUntil!) ||
            _attempts >= 5 ||
            code is! String ||
            !_sameSecret(code, _pairing!)) {
          _attempts++;
          _reply(request, 403, {
            'error': 'Pairing code is invalid, expired or rate-limited.',
          });
          return;
        }
        _pairing = null;
        final issued = _newToken();
        final tokens = _tokens.putIfAbsent(origin!, () => [])..add(issued);
        if (tokens.length > _maxTokensPerOrigin) tokens.removeAt(0);
        await store.saveSetting('browser_pair_tokens', jsonEncode(_tokens));
        _reply(request, 200, {'token': issued});
        return;
      }
      if (!_authorized(request.headers.value('authorization'), origin)) {
        _reply(request, 401, {
          'error': 'Pair the extension with Grindset first.',
        });
        return;
      }
      if (request.uri.path == '/v1/rules' && request.method == 'GET') {
        _reply(request, 200, restrictions());
        lastPolicyRequestAt = now();
        _noteExtension(request.uri.queryParameters);
      } else if (request.uri.path == '/v1/heartbeat' &&
          request.method == 'POST') {
        final body = await _body(request);
        if (body.keys.any(
              (key) => !{
                'browser',
                'domain',
                'focused',
                'windowFocused',
                'mediaPlaying',
                'instance',
              }.contains(key),
            ) ||
            !_browsers.containsKey(body['browser']) ||
            body['focused'] is! bool ||
            (body.containsKey('windowFocused') &&
                body['windowFocused'] is! bool) ||
            body['mediaPlaying'] is! bool ||
            (body['instance'] != null &&
                (body['instance'] is! String ||
                    (body['instance'] as String).isEmpty ||
                    (body['instance'] as String).length > 128))) {
          throw const FormatException('Invalid heartbeat.');
        }
        final browserSource = _browsers[body['browser']]!;
        final focused = body['focused'] == true;
        final windowFocused = body.containsKey('windowFocused')
            ? body['windowFocused'] == true
            : focused;
        if (windowFocused) {
          _lastHeartbeat[browserSource] = now();
        }
        final domain = body['domain'];
        if (domain != null &&
            (domain is! String || websiteHost(domain) == null)) {
          throw const FormatException('Host identifiers only.');
        }
        final instance = body['instance'] as String?;
        final ownerKey = instance == null ? origin : '$origin|$instance';
        if (trackingEnabled() && focused && domain is String) {
          _observations[browserSource] = BrowserObservation(
            source: 'web:${websiteHost(domain)}',
            observedAt: now(),
            mediaPlaying: body['mediaPlaying'] == true,
          );
          _observationOrigins[browserSource] = ownerKey;
        } else if (!trackingEnabled() ||
            _observationOrigins[browserSource] == ownerKey) {
          _observations.remove(browserSource);
          _observationOrigins.remove(browserSource);
        }
        _reply(request, 200, {'enabled': trackingEnabled()});
      } else if (request.uri.path == '/v1/pass' &&
          request.method == 'POST' &&
          askForPass != null) {
        final body = await _body(request);
        final domain = body['domain'];
        final reason = body['reason'];
        if (body.keys.any((key) => key != 'domain' && key != 'reason') ||
            domain is! String ||
            websiteHost(domain) == null ||
            reason is! String ||
            reason.trim().isEmpty ||
            reason.length > 120) {
          throw const FormatException('Invalid request.');
        }
        try {
          final verdict = await askForPass!(websiteHost(domain)!, reason);
          _reply(request, 200, {
            'allow': verdict.allow,
            'message': verdict.message,
            'minutes': ?verdict.minutes,
          });
        } on Exception catch (error) {
          // The AI check's own errors are written for people.
          _reply(request, 200, {'allow': false, 'message': '$error'});
        }
      } else if (request.uri.path == '/v1/site' &&
          request.method == 'POST' &&
          siteStatus != null) {
        final body = await _body(request);
        final domain = body['domain'];
        if (body.keys.any((key) => key != 'domain') ||
            (domain != null &&
                (domain is! String || websiteHost(domain) == null))) {
          throw const FormatException('Invalid request.');
        }
        _reply(
          request,
          200,
          siteStatus!(domain == null ? null : websiteHost(domain as String)),
        );
      } else if (request.uri.path == '/v1/limit' &&
          request.method == 'POST' &&
          limitSite != null) {
        final body = await _body(request);
        final domain = body['domain'];
        final minutes = body['minutes'];
        final rule = body['rule'];
        if (body.keys.any(
              (key) => !{'domain', 'minutes', 'rule'}.contains(key),
            ) ||
            domain is! String ||
            websiteHost(domain) == null ||
            minutes is! int ||
            minutes < 1 ||
            minutes > 1440 ||
            (rule != null &&
                (rule is! String || rule.isEmpty || rule.length > 128))) {
          throw const FormatException('Invalid request.');
        }
        try {
          _reply(
            request,
            200,
            await limitSite!(
              websiteHost(domain)!,
              minutes,
              rule: rule as String?,
            ),
          );
        } on SiteLimitRefused catch (refused) {
          _reply(request, 409, {
            'error': refused.message,
            if (refused.unlockPause) 'unlockPause': true,
          });
        }
      } else {
        _reply(request, 404, {'error': 'Unknown browser request.'});
      }
    } on FormatException {
      _reply(request, 400, {
        'error': 'Invalid request. Send host identifiers, never page URLs or titles.',
      });
    } on Object {
      // Never log a request body or reflect it into an error response.
      try {
        _reply(request, 503, {
          'error': 'The local browser bridge is unavailable.',
        });
      } catch (_) {
        /* Disconnected client. */
      }
    } finally {
      try {
        await request.response.close();
      } on Object {
        /* Disconnected client. */
      }
    }
  }

  Future<void> close() async {
    _observations.clear();
    _extensions.clear();
    lastPolicyRequestAt = null;
    await _server?.close(force: true);
    _server = null;
    await Future.wait(_requests.toList());
  }
}

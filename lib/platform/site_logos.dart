import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../core/activity.dart';

/// Website logos, fetched once from the site itself and kept on disk.
///
/// Requests go only to the site being shown (its home page and icon files),
/// never to a third-party icon service, and carry no cookies or account data.
class SiteLogos {
  SiteLogos(this.directory);
  final Directory directory;

  static const _maxBytes = 512 * 1024;
  static const _keep = Duration(days: 30);
  static const _retry = Duration(days: 3);

  final _memory = <String, Uint8List?>{};
  final _loading = <String, Future<Uint8List?>>{};
  int _running = 0;
  final _waiting = <Completer<void>>[];

  /// The logo if it is already loaded; null while loading or if none.
  Uint8List? cached(String host) => _memory[host];

  /// Loads a logo from disk, or from the site when missing or stale.
  Future<Uint8List?> load(String host) {
    if (_memory.containsKey(host)) return Future.value(_memory[host]);
    return _loading[host] ??= _load(host)
        // A block body: returning the removed future would make the load
        // wait for itself and never finish.
        .whenComplete(() {
          _loading.remove(host);
        });
  }

  static bool _isPublicHost(String host) {
    final normalized = websiteHost(host);
    if (normalized == null || !normalized.contains('.')) return false;
    if (normalized == 'localhost' ||
        normalized.endsWith('.localhost') ||
        normalized.endsWith('.local') ||
        normalized.endsWith('.internal') ||
        normalized.endsWith('.lan') ||
        normalized.endsWith('.home.arpa')) {
      return false;
    }
    if (InternetAddress.tryParse(normalized) != null) return false;
    return true;
  }

  static bool _isPublicAddress(InternetAddress address) {
    if (address.isLoopback || address.isLinkLocal || address.isMulticast) {
      return false;
    }
    final raw = address.rawAddress;
    if (address.type == InternetAddressType.IPv4 && raw.length == 4) {
      final a = raw[0];
      final b = raw[1];
      if (a == 0 ||
          a == 10 ||
          a == 127 ||
          (a == 100 && b >= 64 && b <= 127) ||
          (a == 169 && b == 254) ||
          (a == 172 && b >= 16 && b <= 31) ||
          (a == 192 && b == 168) ||
          (a == 198 && (b == 18 || b == 19)) ||
          a >= 224) {
        return false;
      }
      return true;
    }
    if (address.type == InternetAddressType.IPv6 && raw.length == 16) {
      final allZero = raw.every((byte) => byte == 0);
      if (allZero) return false;
      // Unique local (fc00::/7), link-local (fe80::/10), IPv4-mapped (::ffff:0:0/96)
      if ((raw[0] & 0xfe) == 0xfc) return false;
      if (raw[0] == 0xfe && (raw[1] & 0xc0) == 0x80) return false;
      final ipv4Mapped =
          raw.sublist(0, 10).every((b) => b == 0) &&
          raw[10] == 0xff &&
          raw[11] == 0xff;
      if (ipv4Mapped) {
        return _isPublicAddress(
          InternetAddress.fromRawAddress(Uint8List.fromList(raw.sublist(12))),
        );
      }
      return true;
    }
    return false;
  }

  /// Whether an icon or redirect for [baseHost] may come from [targetHost]:
  /// the site itself or below it. Its parent may be a public suffix, as
  /// `co.uk` or `github.io` are, where anyone can have a name.
  @visibleForTesting
  static bool allowedTargetHost(String targetHost, String baseHost) {
    final target = websiteHost(targetHost);
    final base = websiteHost(baseHost);
    if (target == null || base == null || !_isPublicHost(target)) return false;
    return target == base || target.endsWith('.$base');
  }

  static String _cacheFileName(String host) =>
      'logo_${base64Url.encode(utf8.encode(host)).replaceAll('=', '')}';

  Future<Uint8List?> _load(String host) async {
    final normalized = websiteHost(host);
    if (normalized == null || !_isPublicHost(normalized)) {
      return _memory[host] = null;
    }
    final file = File(
      '${directory.path}${Platform.pathSeparator}${_cacheFileName(normalized)}',
    );
    Uint8List? logo;
    Uint8List? old;
    try {
      final stat = await file.stat();
      if (stat.type == FileSystemEntityType.file) {
        final saved = stat.size == 0 ? null : await file.readAsBytes();
        if (DateTime.now().difference(stat.modified) <
            (saved == null ? _retry : _keep)) {
          return _memory[host] = saved;
        }
        // Shown until the site gives a newer one, so offline too.
        if (saved != null) _memory[host] = old = saved;
      }
    } on FileSystemException {
      // Not cached yet.
    }
    await _slot();
    var reached = false;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..userAgent = 'Mozilla/5.0 (compatible; Grindset)';
    try {
      // A slow or stalling site gives up quickly and keeps its letter tile.
      (logo, reached) = await _fetch(normalized, client).timeout(
        const Duration(seconds: 20),
        onTimeout: () {
          client.close(force: true);
          return (null, false);
        },
      );
    } finally {
      client.close(force: true);
      _release();
    }
    // Offline or the site did not answer: try again next time Grindset
    // starts, not in a few days.
    if (logo == null && !reached) return _memory[host] = old;
    try {
      await directory.create(recursive: true);
      // An empty file remembers "no logo" so the site is not asked again
      // for a few days.
      await file.writeAsBytes(logo ?? Uint8List(0), flush: true);
    } on FileSystemException {
      // Still shown this session.
    }
    return _memory[host] = logo;
  }

  // At most four sites at a time, so a big rule does not open dozens of
  // connections at once.
  Future<void> _slot() async {
    if (_running < 4) {
      _running++;
      return;
    }
    final turn = Completer<void>();
    _waiting.add(turn);
    await turn.future;
  }

  void _release() {
    if (_waiting.isEmpty) {
      _running--;
    } else {
      _waiting.removeAt(0).complete();
    }
  }

  /// The logo, and whether the site answered at all.
  Future<(Uint8List?, bool)> _fetch(String host, HttpClient client) async {
    var reached = false;
    Future<(Uint8List, Uri)?> get(Uri uri, {bool start = false}) => _get(
      client,
      uri,
      baseHost: host,
      start: start,
      answered: () => reached = true,
    );
    try {
      final home = Uri.https(host, '/');
      final candidates = <Uri>[];
      // The icons are declared near the top, so a big page's start is enough.
      final page = await get(home, start: true);
      if (page != null) {
        candidates.addAll(
          _iconLinks(utf8.decode(page.$1, allowMalformed: true), page.$2),
        );
      }
      candidates.addAll([
        home.resolve('/apple-touch-icon.png'),
        home.resolve('/favicon.ico'),
      ]);
      // Keep the sharpest: a site's first icon is often a tiny favicon.
      final tried = <Uri>{};
      Uint8List? best;
      var bestWidth = 0;
      for (final uri in candidates) {
        if (uri.scheme != 'https' ||
            uri.userInfo.isNotEmpty ||
            (uri.hasPort && uri.port != 443) ||
            !allowedTargetHost(uri.host, host) ||
            !tried.add(uri) ||
            tried.length > 6) {
          continue;
        }
        final body = await get(uri);
        if (body == null) continue;
        final width = await _width(body.$1);
        if (width > bestWidth) {
          best = body.$1;
          bestWidth = width;
        }
        if (bestWidth >= 96) break;
      }
      return (bestWidth >= 16 ? best : null, reached);
    } catch (_) {
      return (null, reached);
    }
  }

  /// The body and final address of a successful small response, or with
  /// [start] the first [_maxBytes] of a bigger one. [answered] is called
  /// once the site responds, whatever the status.
  Future<(Uint8List, Uri)?> _get(
    HttpClient client,
    Uri uri, {
    required String baseHost,
    bool start = false,
    required void Function() answered,
  }) async {
    try {
      var current = uri;
      for (var hops = 0; hops < 5; hops++) {
        if (current.scheme != 'https' ||
            current.userInfo.isNotEmpty ||
            (current.hasPort && current.port != 443) ||
            !allowedTargetHost(current.host, baseHost)) {
          return null;
        }
        final resolved = await InternetAddress.lookup(
          current.host,
        ).timeout(const Duration(seconds: 5));
        if (resolved.isEmpty || !resolved.every(_isPublicAddress)) {
          return null;
        }
        final request = await client
            .getUrl(current)
            .timeout(const Duration(seconds: 8));
        request.followRedirects = false;
        final response = await request.close().timeout(
          const Duration(seconds: 10),
        );
        answered();
        if (response.isRedirect) {
          final location = response.headers.value(HttpHeaders.locationHeader);
          await response
              .drain<void>()
              .timeout(const Duration(seconds: 5))
              .catchError((_) {});
          if (location == null || location.isEmpty) return null;
          current = current.resolve(location);
          continue;
        }
        if (response.statusCode != 200 ||
            (!start && response.contentLength > _maxBytes)) {
          await response
              .drain<void>()
              .timeout(const Duration(seconds: 5))
              .catchError((_) {});
          return null;
        }
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response.timeout(
          const Duration(seconds: 10),
        )) {
          bytes.add(chunk);
          if (bytes.length > _maxBytes) {
            if (!start) return null;
            break;
          }
        }
        return (bytes.takeBytes(), current);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Icons the page declares, best first: touch icons are large PNGs, then
  /// the biggest declared icon. SVG cannot be shown, so it is skipped.
  static List<Uri> _iconLinks(String html, Uri page) {
    final found = <(int, Uri)>[];
    for (final tag in RegExp(
      r'<link\b[^>]*>',
      caseSensitive: false,
    ).allMatches(html).map((m) => m[0]!)) {
      String? attribute(String name) => RegExp(
        '\\b$name\\s*=\\s*("([^"]*)"|\'([^\']*)\'|([^\\s>]+))',
        caseSensitive: false,
      ).firstMatch(tag)?.let((m) => m[2] ?? m[3] ?? m[4]);
      final rel = attribute('rel')?.toLowerCase() ?? '';
      final href = attribute('href');
      if (href == null || !rel.contains('icon')) continue;
      final type = attribute('type')?.toLowerCase() ?? '';
      if (type.contains('svg') || href.toLowerCase().contains('.svg')) {
        continue;
      }
      final Uri uri;
      try {
        uri = page.resolve(href.trim());
      } on FormatException {
        continue;
      }
      final size =
          int.tryParse(
            RegExp(r'(\d+)x\d+').firstMatch(attribute('sizes') ?? '')?[1] ?? '',
          ) ??
          0;
      final rank = rel.contains('apple-touch-icon') ? 1000 + size : size;
      found.add((rank, uri));
    }
    found.sort((a, b) => b.$1.compareTo(a.$1));
    return [for (final entry in found) entry.$2];
  }

  /// The image's width, or 0 when it cannot be shown or would be invisible
  /// on the white tile (a white logo on a transparent background).
  static Future<int> _width(Uint8List bytes) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final width = descriptor.width;
      final height = descriptor.height;
      if (width <= 0 || height <= 0 || width > 4096 || height > 4096) return 0;
      codec = await descriptor.instantiateCodec(
        targetWidth: width > 128 ? 128 : width,
      );
      final frame = await codec.getNextFrame();
      image = frame.image;
      final pixels = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (pixels == null) return 0;
      var visible = 0;
      var opaque = 0;
      for (var i = 0; i + 3 < pixels.lengthInBytes; i += 4) {
        if (pixels.getUint8(i + 3) < 128) continue;
        opaque++;
        final light =
            pixels.getUint8(i) > 230 &&
            pixels.getUint8(i + 1) > 230 &&
            pixels.getUint8(i + 2) > 230;
        if (!light) visible++;
      }
      return opaque > 0 && visible >= opaque * .05 ? width : 0;
    } catch (_) {
      return 0;
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }
}

extension _Let<T> on T {
  R let<R>(R Function(T) f) => f(this);
}

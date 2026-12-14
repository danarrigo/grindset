import 'dart:convert';

import '../data/local_store.dart';
import 'app_updates.dart';

/// Looks for a newer release once a day while Grindset runs, and remembers
/// what was found, dismissed and announced on this device.
class UpdateWatch {
  UpdateWatch({
    required this.store,
    required this.installed,
    required this.android,
    required this.now,
    required this.open,
    this.loadRelease,
    this.notify,
    this.onChange,
  });
  final LocalStore store;

  /// This installation's version.
  final String installed;
  final bool android;
  final DateTime Function() now;

  /// Opens an address in the person's browser. Returns whether it did.
  final Future<bool> Function(Uri) open;
  final Future<AppRelease> Function()? loadRelease;

  /// Shows the system notification. Returns false when the system blocks it,
  /// so a later check tries again.
  final Future<bool> Function(AppRelease release, Uri download)? notify;
  void Function()? onChange;

  static const every = Duration(days: 1);

  /// After a request that never reached the server.
  static const retry = Duration(hours: 1);

  AppRelease? _newer;
  String? _dismissed;
  DateTime? _checked;
  DateTime? _failed;
  Future<void>? _loaded;
  Future<void>? _checking;
  bool _closed = false;

  /// The newer release to tell the person about, unless they dismissed it.
  AppRelease? get available => _newer?.version == _dismissed ? null : _newer;

  Uri downloadUrl(AppRelease release) => release.downloadUrl(android: android);

  Future<void> load() => _loaded ??= () async {
    try {
      _checked = DateTime.tryParse(
        await store.setting('update_checked_at') ?? '',
      );
      _dismissed = await store.setting('update_dismissed');
      final saved = await store.setting('update_release');
      if (saved == null || saved.isEmpty) return;
      try {
        final data = jsonDecode(saved) as Map<String, dynamic>;
        final release = AppRelease(
          version: data['version'] as String,
          notes: data['notes'] as String,
        );
        // Gone once this installation has caught up.
        if (release.isNewerThan(installed)) _newer = release;
        onChange?.call();
      } catch (_) {
        // Ignore a corrupt cached release so future checks can refresh it.
      }
    } catch (_) {
      _loaded = null;
      rethrow;
    }
  }();

  bool _due(DateTime time) {
    bool passed(DateTime? since, Duration wait) =>
        since == null ||
        // A clock set back must not postpone checks indefinitely.
        since.isAfter(time) ||
        time.difference(since) >= wait;
    return passed(_checked, every) && passed(_failed, retry);
  }

  /// Reads the feed if a day has passed. Cheap to call every second.
  Future<void> checkIfDue() =>
      _checking ??= _check().whenComplete(() => _checking = null);

  Future<void> _check() async {
    await load();
    final time = now();
    if (_closed || !_due(time)) return;
    AppRelease release;
    try {
      release = await (loadRelease?.call() ?? const AppUpdates().latest());
    } on UpdateFeedUnavailable {
      await _read(time);
      return;
    } on FormatException {
      await _read(time);
      return;
    } catch (_) {
      _failed = time;
      return;
    }
    if (_closed) return;
    final newer = release.isNewerThan(installed) ? release : null;
    await _read(time);
    await store.saveSetting(
      'update_release',
      newer == null
          ? ''
          : jsonEncode({'version': newer.version, 'notes': newer.notes}),
    );
    _newer = newer;
    onChange?.call();
    if (newer != null) await _announce(newer);
  }

  Future<void> _read(DateTime time) async {
    if (_closed) return;
    _checked = time;
    _failed = null;
    await store.saveSetting('update_checked_at', time.toIso8601String());
  }

  Future<void> _announce(AppRelease release) async {
    final show = notify;
    if (show == null || _closed) return;
    if (await store.setting('update_notified') == release.version) return;
    try {
      if (!await show(release, downloadUrl(release))) return;
    } catch (_) {
      // Left unannounced, so a later read tries again.
      return;
    }
    if (!_closed) await store.saveSetting('update_notified', release.version);
  }

  /// Hides the card until a version newer than this one appears.
  Future<void> dismiss() async {
    final release = _newer;
    if (release == null) return;
    _dismissed = release.version;
    onChange?.call();
    await store.saveSetting('update_dismissed', release.version);
  }

  /// Opens [version]'s download in the browser; nothing installs by itself.
  Future<bool> download(String version) =>
      open(downloadUrl(AppRelease(version: version, notes: '')));

  Future<void> close() async {
    _closed = true;
    await _checking?.catchError((Object _) {});
  }
}

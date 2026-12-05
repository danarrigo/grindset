import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../platform/app_links.dart';
import '../platform/app_updates.dart';

class UpdatesPanel extends StatefulWidget {
  const UpdatesPanel({
    super.key,
    this.loadVersion,
    this.loadRelease,
    this.openDownload,
    this.android,
    this.playEdition,
  });

  final Future<String> Function()? loadVersion;
  final Future<AppRelease> Function()? loadRelease;

  /// Opens the release download, or the Google Play listing, outside the app.
  final Future<bool> Function(Uri)? openDownload;
  final bool? android;

  /// Google Play updates its own edition. The website APK has another package
  /// name, so it would install beside it as a second app without its data,
  /// and Play's policy allows no update from outside Play.
  final bool? playEdition;

  @override
  State<UpdatesPanel> createState() => _UpdatesPanelState();
}

class _UpdatesPanelState extends State<UpdatesPanel> {
  bool _busy = false;
  String? _installed;
  String? _message;
  AppRelease? _release;

  Future<void> _check() async {
    setState(() {
      _busy = true;
      _message = null;
      _release = null;
    });
    try {
      final installed =
          await (widget.loadVersion?.call() ??
              PackageInfo.fromPlatform().then((info) => info.version));
      final release =
          await (widget.loadRelease?.call() ?? const AppUpdates().latest());
      final newer = release.isNewerThan(installed);
      if (mounted) {
        setState(() {
          _installed = installed;
          _release = newer ? release : null;
          _message = newer
              ? null
              : 'No newer release found. Installed v$installed.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _message = 'Could not check for updates. Check your connection and try again. Your installation has not changed.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _download() async {
    final release = _release;
    if (release == null) return;
    final url = release.downloadUrl(
      android: widget.android ?? Platform.isAndroid,
    );
    try {
      final opened =
          await (widget.openDownload?.call(url) ?? openInBrowser(url));
      if (!opened) throw StateError('Browser did not open.');
      if (mounted) {
        setState(
          () => _message = 'Download opened in your browser. Run the installer or open the APK and approve the update. Do not uninstall your existing release.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              _message = 'Could not open your browser. Download manually: $url',
        );
      }
    }
  }

  Future<void> _openPlay() async {
    setState(() => _message = null);
    try {
      final opened =
          await (widget.openDownload?.call(AppLinks.playListing) ??
              openInBrowser(AppLinks.playListing));
      if (!opened) throw StateError('Google Play did not open.');
    } catch (_) {
      if (mounted) {
        setState(
          () => _message = 'Could not open Google Play. Open the Play Store app and search for Grindset.',
        );
      }
    }
  }

  Widget _play(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('App updates', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 12),
      const Text(
        'Google Play installs updates for this edition of Grindset. To update now, open it in Google Play.',
      ),
      const SizedBox(height: 14),
      OutlinedButton.icon(
        onPressed: _openPlay,
        icon: const Icon(Icons.shop_outlined),
        label: const Text('Open in Google Play'),
      ),
      if (_message != null) ...[
        const SizedBox(height: 12),
        SelectableText(_message!),
      ],
    ],
  );

  @override
  Widget build(BuildContext context) {
    if (widget.playEdition ?? appFlavor == 'play') return _play(context);
    final supported =
        widget.android != null || Platform.isWindows || Platform.isAndroid;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('App updates', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        const Text(
          'Updates never install on their own. Install them over this version to keep your data.',
        ),
        const SizedBox(height: 14),
        OutlinedButton.icon(
          onPressed: _busy || !supported ? null : _check,
          icon: const Icon(Icons.system_update_outlined),
          label: Text(_busy ? 'Checking...' : 'Check for updates'),
        ),
        if (_release case final release?) ...[
          const SizedBox(height: 16),
          Text(
            'Grindset ${release.version} is available',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (_installed != null) Text('Installed v$_installed'),
          const SizedBox(height: 8),
          Text(release.notes),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _download,
            icon: const Icon(Icons.open_in_browser_rounded),
            label: const Text('Download update'),
          ),
        ],
        if (_message != null) ...[
          const SizedBox(height: 12),
          SelectableText(_message!),
        ],
      ],
    );
  }
}

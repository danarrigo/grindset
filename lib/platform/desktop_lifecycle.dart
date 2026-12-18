// tray_manager's 0.5 API, which its newer releases keep as a deprecated bridge
// to the native one.
// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'native_tracker.dart';

import 'package:launch_at_startup/launch_at_startup.dart';
import 'package:tray_manager/legacy.dart';
import 'package:window_manager/window_manager.dart';

/// Keep a user-session tray app, not a Windows service in the wrong desktop.
class DesktopLifecycle with WindowListener, TrayListener {
  DesktopLifecycle({
    required this.quit,
    this.manageStartup = true,
    LaunchAtStartup? startup,
    TrayManager? tray,
  }) : _startup = startup ?? launchAtStartup,
       _tray = tray ?? trayManager;
  final Future<void> Function() quit;
  final bool manageStartup;
  final LaunchAtStartup _startup;
  final TrayManager _tray;
  Future<void> _restrictionWork = Future.value();
  int _restrictionEpoch = 0;
  bool _restrictionRequested = false;
  bool _restrictionVisible = false;

  /// Whether the window can be seen: not hidden in the tray or minimized.
  final visible = ValueNotifier(true);

  Future<void> initialize({bool background = false}) async {
    await windowManager.ensureInitialized();
    if (manageStartup) {
      _startup.setup(
        appName: 'Grindset',
        appPath: Platform.resolvedExecutable,
        args: ['--background'],
      );
    }
    await _tray.setIcon('assets/tray.ico');
    await _tray.setToolTip(_toolTip);
    await _tray.setContextMenu(_menu());
    _tray.addListener(this);
    windowManager.addListener(this);
    await windowManager.setPreventClose(true);
    await windowManager.waitUntilReadyToShow(
      WindowOptions(
        size: const Size(1120, 720),
        minimumSize: const Size(840, 560),
        center: true,
        title: 'Grindset',
        backgroundColor: const Color(0xFF09090A),
      ),
    );
    // The SDK callback is void-returning; do not discard visibility failures
    // or finish initialization before the OS show/hide operation completes.
    if (background) {
      await windowManager.hide();
    } else {
      await show();
    }
    visible.value = !background;
  }

  static const _plainToolTip = 'Grindset - foreground activity and focus';
  String _toolTip = _plainToolTip;

  /// Sets the tray icon's hover text; null gives it its own again.
  Future<void> setTrayHover(String? text) async {
    final toolTip = text ?? _plainToolTip;
    if (toolTip == _toolTip) return;
    await _tray.setToolTip(toolTip);
    _toolTip = toolTip;
  }

  /// Whether Grindset starts when the user signs in to Windows, including
  /// Task Manager's Startup apps switch. Null where startup is not managed.
  Future<bool?> startupEnabled() async =>
      manageStartup ? await _startup.isEnabled() : null;

  Future<void> enableStartup() async {
    if (manageStartup) await _startup.enable();
  }

  Future<void> disableStartup() async {
    if (manageStartup) await _startup.disable();
  }

  Future<void> show() async {
    await windowManager.show();
    await windowManager.restore();
    await windowManager.focus();
  }

  Future<void> _serializeRestriction(Future<void> Function() action) {
    final operation = _restrictionWork.then((_) => action());
    _restrictionWork = operation.catchError((Object _) {});
    return operation;
  }

  Future<bool> showRestriction(ForegroundApp app) async {
    final epoch = ++_restrictionEpoch;
    _restrictionRequested = true;
    var shown = false;
    try {
      await _serializeRestriction(() async {
        if (epoch != _restrictionEpoch) return;
        final status = await NativeTracker.windowsChannel
            .invokeMethod<String>('presentRestriction', {
              'pid': app.processId,
              'source': app.source,
            })
            .timeout(const Duration(seconds: 5));
        _restrictionVisible = shown = status == 'shown';
        if (shown) visible.value = true;
      });
    } finally {
      if (!shown && epoch == _restrictionEpoch) _restrictionRequested = false;
    }
    return shown && epoch == _restrictionEpoch;
  }

  Future<void> dismissRestriction() {
    if (!_restrictionRequested && !_restrictionVisible) return Future.value();
    final epoch = ++_restrictionEpoch;
    _restrictionRequested = false;
    return _serializeRestriction(() async {
      if (epoch != _restrictionEpoch) return;
      try {
        await NativeTracker.windowsChannel
            .invokeMethod<void>('dismissRestriction')
            .timeout(const Duration(seconds: 5));
        _restrictionVisible = false;
      } catch (_) {
        _restrictionVisible = true;
        rethrow;
      }
    });
  }

  static const _keepRunningTask = 'Grindset strict mode';

  /// While strict mode is locked, Windows reopens Grindset in the background
  /// every minute if it was ended, and Quit is unavailable.
  Future<void> keepRunning(bool locked) async {
    _quitLocked = locked;
    await _tray.setContextMenu(_menu());
    final result = await Process.run('schtasks.exe', [
      if (locked) ...[
        '/create',
        '/tn',
        _keepRunningTask,
        '/sc',
        'minute',
        '/mo',
        '1',
        '/f',
        '/tr',
        '"${Platform.resolvedExecutable}" --background',
      ] else ...[
        '/delete',
        '/tn',
        _keepRunningTask,
        '/f',
      ],
    ]);
    // Deleting a task that does not exist is fine.
    if (locked && result.exitCode != 0) {
      throw StateError('Could not keep Grindset running: ${result.stderr}');
    }
  }

  bool _quitLocked = false;

  /// The study switch's item, as last set: its label and what a click asks.
  ({bool start, String source, String label})? _study;

  /// Told when the study item is clicked: start a study period for
  /// `source`, or end the running one.
  void Function(bool start, String source)? onStudy;

  /// The study switch's keyboard shortcut, shown beside its item.
  String? _studyShortcut;

  /// Shows the study switch's item above "Open Grindset", or removes it.
  /// With [shortcut], the item shows it too.
  Future<void> setStudyItem(
    ({bool start, String source, String label})? item, {
    String? shortcut,
  }) async {
    if (item == _study && shortcut == _studyShortcut) return;
    _study = item;
    _studyShortcut = shortcut;
    await _tray.setContextMenu(_menu());
  }

  Menu _menu() => Menu(
    items: [
      if (_study case final study?)
        MenuItem(
          key: 'study',
          label: _studyShortcut == null
              ? study.label
              : '${study.label}\t$_studyShortcut',
        ),
      MenuItem(key: 'open', label: 'Open Grindset'),
      MenuItem.separator(),
      MenuItem(
        key: 'quit',
        label: _quitLocked
            ? 'Quit (paused by strict mode)'
            : 'Quit (stops tracking)',
        disabled: _quitLocked,
      ),
    ],
  );

  @override
  void onWindowEvent(String eventName) {
    switch (eventName) {
      case 'show' || 'restore':
        visible.value = true;
      case 'hide' || 'minimize':
        visible.value = false;
    }
  }

  @override
  void onWindowClose() {
    if (!_restrictionRequested) unawaited(windowManager.hide());
  }

  @override
  void onTrayIconMouseDown() {
    unawaited(show());
  }

  @override
  void onTrayIconRightMouseDown() {
    unawaited(_tray.popUpContextMenu());
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    if (menuItem.key == 'study') {
      if (_study case final study?) onStudy?.call(study.start, study.source);
    }
    if (menuItem.key == 'open') unawaited(show());
    if (menuItem.key == 'quit' && !_quitLocked) unawaited(quit());
  }

  Future<void> dispose() async {
    await dismissRestriction();
    await _restrictionWork;
    _tray.removeListener(this);
    windowManager.removeListener(this);
    await _tray.destroy();
  }
}

import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart';

import '../core/activity.dart';
import 'windows_browsers.dart';

class AndroidTrackingStatus {
  const AndroidTrackingStatus({
    required this.enabled,
    required this.running,
    required this.blockingEnabled,
    this.hasUsageAccess,
    this.instantAvailable = false,
    this.instantEnabled = false,
    this.error,
  });
  factory AndroidTrackingStatus.fromMap(Map<String, dynamic> value) =>
      AndroidTrackingStatus(
        enabled: value['enabled'] == true,
        running: value['running'] == true,
        blockingEnabled: value['blockingEnabled'] == true,
        hasUsageAccess: value['hasUsageAccess'] as bool?,
        instantAvailable: value['instantAvailable'] == true,
        instantEnabled: value['instantEnabled'] == true,
        error: value['error'] as String?,
      );
  final bool enabled;
  final bool running;
  final bool blockingEnabled;
  final bool? hasUsageAccess;

  /// The Google Play edition can cover blocked apps the moment they open.
  final bool instantAvailable;
  final bool instantEnabled;
  final String? error;
}

class WindowsActivityStatus {
  const WindowsActivityStatus({
    required this.current,
    required this.idle,
    required this.idleKnown,
    required this.mediaAvailable,
    required this.mediaPlaying,
    this.host,
    this.newTab = false,
    this.typing = false,
    this.typingIdle = Duration.zero,
  });
  factory WindowsActivityStatus.fromMap(Map<String, dynamic> value) =>
      WindowsActivityStatus(
        current: value['current'] == true,
        idle: Duration(milliseconds: value['idleMs'] as int? ?? 0),
        idleKnown: value['idleKnown'] == true,
        mediaAvailable: value['mediaAvailable'] == true,
        mediaPlaying: value['mediaPlaying'] == true,
        host: websiteHost(value['host'] as String? ?? ''),
        newTab: value['host'] == '',
        typing: value['typing'] == true,
        typingIdle: Duration(milliseconds: value['typingIdleMs'] as int? ?? 0),
      );
  final bool current;
  final Duration idle;
  final bool idleKnown;
  final bool mediaAvailable;
  final bool mediaPlaying;

  /// The site in the browser's address bar, when asked for and readable.
  final String? host;

  /// Whether the address bar could be read, but no site is open yet.
  final bool newTab;

  /// Whether another address is being typed, so [host] is the site that was
  /// there before.
  final bool typing;

  /// How long ago the text in the address bar last changed, while [typing].
  final Duration typingIdle;
}

class ForegroundApp {
  const ForegroundApp(
    this.source,
    this.label, {
    this.processId = 0,
    this.mediaProcessId = 0,
  });
  final String source;
  final String label;
  final int processId;

  /// The process that plays a Store app's sound: the app inside the frame
  /// host. 0 when it is [processId].
  final int mediaProcessId;
}

/// Platform access is deliberately separate from timers and rule accounting.
class NativeTracker {
  static const channel = MethodChannel('app.grindset/usage');
  static const windowsChannel = MethodChannel('app.grindset/windows');
  static final _closeDesktop = DynamicLibrary.open(
    'user32.dll',
  ).lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseDesktop');
  bool get isWindows =>
      Platform.isWindows && !Platform.environment.containsKey('FLUTTER_TEST');
  bool get isAndroid => Platform.isAndroid;
  bool get supported => isWindows || isAndroid;

  Future<bool> hasAccess() async {
    if (isWindows) return true;
    if (isAndroid) {
      return await channel
              .invokeMethod<bool>('hasUsageAccess')
              .timeout(const Duration(seconds: 20)) ??
          false;
    }
    return false;
  }

  void bindWindowsForeground(void Function()? onChanged) {
    windowsChannel.setMethodCallHandler(
      onChanged == null
          ? null
          : (call) async {
              if (call.method == 'foregroundChanged') onChanged();
              if (call.method == 'studyHotkey') onWindowsStudyHotkey?.call();
            },
    );
  }

  /// Told when the study switch's system-wide shortcut is pressed.
  void Function()? onWindowsStudyHotkey;

  /// Asks Windows for the study switch's shortcut, or gives it back.
  /// Returns whether Grindset holds it now.
  Future<bool> setWindowsStudyHotkey(bool enabled) async =>
      await windowsChannel.invokeMethod<bool>('setStudyHotkey', {
        'enabled': enabled,
      }) ??
      false;

  Future<bool> setWindowsForegroundWatch(bool enabled) async =>
      await windowsChannel.invokeMethod<bool>('setForegroundWatch', {
        'enabled': enabled,
      }) ??
      false;

  Future<void> requestAccess() async {
    if (isAndroid) await channel.invokeMethod<void>('requestUsageAccess');
  }

  static int _uwpChildPid(int hostWindow, int hostPid) {
    final result = calloc<Uint32>();
    final childPid = calloc<Uint32>();
    final className = wsalloc(64);
    late final NativeCallable<WNDENUMPROC> callback;
    callback = NativeCallable<WNDENUMPROC>.isolateLocal((int hwnd, int lParam) {
      GetWindowThreadProcessId(hwnd, childPid);
      if (childPid.value != 0 && childPid.value != hostPid) {
        final len = GetClassName(hwnd, className, 64);
        final cls = len > 0 ? className.toDartString(length: len) : '';
        if (cls == 'Windows.UI.Core.CoreWindow' || result.value == 0) {
          result.value = childPid.value;
          if (cls == 'Windows.UI.Core.CoreWindow') return 0;
        }
      }
      return 1;
    }, exceptionalReturn: 0);
    try {
      EnumChildWindows(hostWindow, callback.nativeFunction, 0);
      return result.value;
    } finally {
      callback.close();
      calloc.free(result);
      calloc.free(childPid);
      calloc.free(className);
    }
  }

  /// The browsers Windows lists as installed.
  Set<String> installedBrowsers() =>
      Platform.isWindows ? windowsBrowsers() : const {};

  /// The program at [path], by its file name. Minecraft runs in the Java its
  /// launcher brings along, so that Java is Minecraft. Other Java apps are not.
  /// Executable in restriction_window.cpp must agree.
  @visibleForTesting
  static String windowsExecutable(String path) {
    final lower = path.toLowerCase();
    final name = p.windows.basename(lower);
    return name == 'javaw.exe' && _minecraftJava.hasMatch(lower)
        ? 'minecraft.exe'
        : name;
  }

  static final _minecraftJava = RegExp('java-runtime-|jre-legacy|minecraft');

  static String? _processExecutableName(int processId) {
    final size = calloc<Uint32>()..value = 32768;
    final buffer = wsalloc(32768);
    var process = 0;
    try {
      process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, processId);
      if (process == 0 ||
          QueryFullProcessImageName(process, 0, buffer, size) == 0) {
        return null;
      }
      return windowsExecutable(buffer.toDartString());
    } finally {
      if (process != 0) CloseHandle(process);
      calloc.free(size);
      calloc.free(buffer);
    }
  }

  ForegroundApp? foreground() {
    if (!isWindows) return null;
    // A secure/locked desktop isn't the user's interactive desktop.
    final desktop = OpenInputDesktop(0, 0, DESKTOP_READOBJECTS);
    if (desktop == 0) return null;
    _closeDesktop(desktop);
    final window = GetForegroundWindow();
    if (window == 0) return null;
    final pid = calloc<Uint32>();
    try {
      GetWindowThreadProcessId(window, pid);
      final name = _processExecutableName(pid.value);
      if (name == null) return null;
      String? hosted;
      var hostedPid = 0;
      if (name == 'applicationframehost.exe') {
        final childPid = _uwpChildPid(window, pid.value);
        if (childPid != 0) hosted = _processExecutableName(childPid);
        if (hosted != null) hostedPid = childPid;
      }
      return windowsForeground(
        name,
        pid.value,
        hostedName: hosted,
        hostedProcessId: hostedPid,
      );
    } finally {
      calloc.free(pid);
    }
  }

  /// The app in front. A Store app is named after the app inside its frame
  /// host, but keeps the frame host's pid: that process owns the window that
  /// is in front, which is what blocking and activity checks compare with.
  /// Sound and media are checked on the hosted app's own process.
  @visibleForTesting
  static ForegroundApp? windowsForeground(
    String name,
    int processId, {
    String? hostedName,
    int hostedProcessId = 0,
  }) {
    final source = hostedName ?? name;
    if (['lockapp.exe', 'logonui.exe'].contains(source)) return null;
    // Window titles are never read, and executable paths never leave here.
    return ForegroundApp(
      'windows:$source',
      source.replaceFirst(RegExp(r'\.exe$'), ''),
      processId: processId,
      mediaProcessId: hostedName == null ? 0 : hostedProcessId,
    );
  }

  /// Closes the current tab of the browser [processId] while it is in front.
  Future<bool> closeBrowserTab(int processId) async =>
      await windowsChannel.invokeMethod<bool>('closeTab', {'pid': processId}) ??
      false;

  /// With [browser], also reads the site from the browser's address bar.
  /// Sound and media are checked on [mediaProcessId] when it is set.
  Future<WindowsActivityStatus> windowsActivity(
    int processId, {
    bool browser = false,
    int mediaProcessId = 0,
  }) async {
    final value = await windowsChannel
        .invokeMapMethod<String, dynamic>('activityState', {
          'pid': processId,
          'mediaPid': mediaProcessId == 0 ? processId : mediaProcessId,
          'browser': browser,
        })
        .timeout(const Duration(seconds: 20));
    return WindowsActivityStatus.fromMap(value ?? {});
  }

  Future<AndroidTrackingStatus> initializeAndroidTracking(bool enabled) async {
    final value = await channel
        .invokeMapMethod<String, dynamic>('initializeTracking', {
          'enabled': enabled,
        })
        .timeout(const Duration(seconds: 20));
    return AndroidTrackingStatus.fromMap(value ?? {});
  }

  Future<AndroidTrackingStatus> setAndroidTracking(bool enabled) async {
    final value = await channel
        .invokeMapMethod<String, dynamic>('setTrackingEnabled', {
          'enabled': enabled,
        })
        .timeout(const Duration(seconds: 20));
    return AndroidTrackingStatus.fromMap(value ?? {});
  }

  Future<AndroidTrackingStatus> androidStatus() async {
    final value = await channel
        .invokeMapMethod<String, dynamic>('trackingStatus')
        .timeout(const Duration(seconds: 20));
    return AndroidTrackingStatus.fromMap(value ?? {});
  }

  void bindAndroidActions({
    required void Function() onDismiss,
    required Future<void> Function() onStopped,
    required void Function() onForegroundChanged,
    required void Function(String source) onPassRequested,
    Future<void> Function(bool start, String? source)? onStudyRequested,
    Future<void> Function()? onActivityCreated,
  }) {
    channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'dismissRequested':
          onDismiss();
        case 'trackingStopped':
          await onStopped();
        case 'foregroundChanged':
          onForegroundChanged();
        case 'passRequested':
          onPassRequested(call.arguments as String);
        case 'studyRequested':
          final arguments = Map<String, dynamic>.from(call.arguments as Map);
          await onStudyRequested?.call(
            arguments['start'] == true,
            arguments['source'] as String?,
          );
        case 'activityCreated':
          await onActivityCreated?.call();
        default:
          throw MissingPluginException(
            'Unknown Android callback: ${call.method}',
          );
      }
    });
  }

  /// Apps on this phone with a home-screen icon: package name to app name.
  Future<Map<String, String>> androidInstalledApps() async {
    final value = await channel
        .invokeMapMethod<String, String>('installedApps')
        .timeout(const Duration(seconds: 20));
    return value ?? {};
  }

  /// Installed Android app labels and PNG icons, keyed by package name.
  /// Packages that are not installed are omitted.
  Future<Map<String, ({String label, Uint8List icon})>> androidAppDetails(
    List<String> packages,
  ) async {
    final details = <String, ({String label, Uint8List icon})>{};
    for (var i = 0; i < packages.length; i += 32) {
      final value = await channel
          .invokeMapMethod<String, dynamic>('appDetails', {
            'packages': packages.sublist(i, math.min(i + 32, packages.length)),
          })
          .timeout(const Duration(seconds: 20));
      for (final MapEntry(:key, :value) in (value ?? {}).entries) {
        details[key] = (
          label: (value as Map)['label'] as String,
          icon: value['icon'] as Uint8List,
        );
      }
    }
    return details;
  }

  /// Icons and names of Windows apps that are running or registered, keyed
  /// by lowercase executable name. Apps that cannot be found are omitted.
  Future<Map<String, ({String label, Uint8List icon})>> windowsAppDetails(
    List<String> executables,
  ) async {
    final details = <String, ({String label, Uint8List icon})>{};
    // The native side looks up a bounded number of apps per call.
    for (var i = 0; i < executables.length; i += 32) {
      final value = await windowsChannel
          .invokeMapMethod<String, dynamic>('appDetails', {
            'executables': executables.sublist(
              i,
              math.min(i + 32, executables.length),
            ),
          })
          .timeout(const Duration(seconds: 20));
      for (final MapEntry(:key, :value) in (value ?? {}).entries) {
        details[key] = (
          label: (value as Map)['label'] as String,
          icon: value['icon'] as Uint8List,
        );
      }
    }
    return details;
  }

  Future<void> openInstantBlocking() =>
      channel.invokeMethod<void>('openInstantBlocking');
  Future<void> requestBlockingAccess() =>
      channel.invokeMethod<void>('requestBlockingAccess');

  /// The tracking notification's title; null gives it its own again.
  Future<void> setAndroidEarnedTitle(String? title) =>
      channel.invokeMethod<void>('setEarnedTitle', {'title': title});

  /// The tracking notification's study button: [label] with what a tap
  /// asks for, starting a study period for [source] or ending one. A null
  /// [label] removes the button.
  Future<void> setAndroidStudy({
    required String? label,
    required String? source,
    required bool start,
  }) => channel.invokeMethod<void>('setStudyAction', {
    'label': label,
    'source': source,
    'start': start,
  });

  /// Keeps the phone from sleeping for at most [limit]. Best effort: without
  /// it, the calm minute can only end late.
  Future<void> keepAndroidAwake(Duration limit) =>
      _awake('keepAwake', {'ms': limit.inMilliseconds});
  Future<void> letAndroidSleep() => _awake('letSleep');

  Future<void> _awake(String method, [Map<String, Object>? arguments]) async {
    if (!isAndroid) return;
    try {
      await channel.invokeMethod<void>(method, arguments);
    } catch (error) {
      debugPrint('Could not change whether the phone may sleep: $error');
    }
  }

  Future<String?> androidForegroundSource() => channel
      .invokeMethod<String>('foregroundSource')
      .timeout(const Duration(seconds: 20));

  Future<List<String>> androidForegroundSources() async {
    try {
      final list = await channel
          .invokeListMethod<String>('foregroundSources')
          .timeout(const Duration(seconds: 20));
      if (list != null) return list;
    } on MissingPluginException {
      // Legacy stub fallback.
    }
    final single = await androidForegroundSource();
    return single == null ? const [] : [single];
  }

  /// [label], [from] and [until] say what blocks it over which span; [from]
  /// is null for a daily limit.
  Future<void> showAndroidBlock(
    String source,
    String message, {
    bool askAi = false,
    String? name,
    String? label,
    DateTime? from,
    DateTime? until,
  }) => channel.invokeMethod<void>('showBlock', {
    'source': source,
    'message': message,
    'askAi': askAi,
    'name': ?name,
    'label': ?label,
    'from': ?from?.millisecondsSinceEpoch,
    'until': ?until?.millisecondsSinceEpoch,
  });

  /// Opens an Android app, as after the AI gave it time.
  Future<void> openAndroidApp(String source) => channel.invokeMethod<void>(
    'openApp',
    {'package': source.substring('android:'.length)},
  );
  Future<void> hideAndroidBlock() => channel.invokeMethod<void>('hideBlock');

  /// Android itself remembers for a few days when which app was blocked, to
  /// leave that time out of the usage history. This makes it forget.
  Future<void> forgetAndroidBlocks() =>
      channel.invokeMethod<void>('forgetBlocked');

  Future<List<UsageInterval>> androidHistory(
    String deviceId,
    DateTime from,
    DateTime until,
  ) async {
    if (!isAndroid) return [];
    final values =
        await channel
            .invokeListMethod<dynamic>('readUsage', {
              'from': from.millisecondsSinceEpoch,
              'until': until.millisecondsSinceEpoch,
            })
            .timeout(const Duration(seconds: 20)) ??
        [];
    return values.map((value) {
      final row = Map<String, dynamic>.from(value as Map);
      return UsageInterval(
        id: '$deviceId:${row['source']}:${row['start']}',
        deviceId: deviceId,
        source: row['source'] as String,
        start: DateTime.fromMillisecondsSinceEpoch(
          row['start'] as int,
          isUtc: true,
        ),
        end: DateTime.fromMillisecondsSinceEpoch(
          row['end'] as int,
          isUtc: true,
        ),
      );
    }).toList();
  }
}

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'app_controller.dart';
import 'core/activity.dart';
import 'data/cloud_sync.dart';
import 'data/device_auth_storage.dart';
import 'data/secure_auth_storage.dart';
import 'data/device_data.dart';
import 'data/legacy_names.dart';
import 'data/local_store.dart';
import 'platform/app_links.dart';
import 'platform/app_updates.dart';
import 'platform/desktop_lifecycle.dart';
import 'platform/browser_bridge.dart';
import 'platform/native_tracker.dart';
import 'platform/completion_alerts.dart';
import 'platform/export_files.dart';
import 'platform/site_logos.dart';
import 'platform/update_watch.dart';
import 'ui/appearance.dart';
import 'ui/while_visible.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  tzdata.initializeTimeZones();
  try {
    final dataArgument = args
        .where((a) => a.startsWith('--data-dir='))
        .firstOrNull;
    final customDirectory = dataArgument?.substring('--data-dir='.length);
    if (customDirectory != null && customDirectory.isEmpty) {
      throw ArgumentError('The data directory must not be empty.');
    }
    final directory = customDirectory == null
        ? await getApplicationSupportDirectory()
        : Directory(customDirectory);
    if (customDirectory == null && Platform.isWindows) {
      await moveLegacyWindowsData(directory);
    }
    await directory.create(recursive: true);
    final store = LocalStore.file(await databaseFile(directory));
    final controller = AppController(
      store: store,
      tracker: NativeTracker(),
      completionAlerts:
          !args.contains('--no-alerts') &&
              (Platform.isWindows || Platform.isAndroid)
          ? CompletionAlerts(android: Platform.isAndroid)
          : null,
    );
    controller.siteLogos = SiteLogos(
      Directory(p.join(directory.path, 'logos')),
    );
    final zone = (await FlutterTimezone.getLocalTimezone()).identifier;
    await controller.initialize(initialTimezone: zone);
    const url = String.fromEnvironment('SUPABASE_URL');
    const key = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
    CloudSync? cloud;
    DeviceAuthStorage? authStorage;
    String? startupWarning = controller.startupNotices.isEmpty
        ? null
        : controller.startupNotices.join(' ');
    // Isolated native acceptance must not reuse a real account's auth storage.
    if (!args.contains('--local-only') && url.isNotEmpty && key.isNotEmpty) {
      try {
        final sessionKey =
            'sb-${Uri.parse(url).host.split('.').first}-auth-token';
        final storage = DeviceAuthStorage(
          SecureAuthStorage(
            key: sessionKey,
            legacy: SharedPreferencesLocalStorage(
              persistSessionKey: sessionKey,
            ),
          ),
        );
        await Supabase.initialize(
          url: url,
          publishableKey: key,
          authOptions: FlutterAuthClientOptions(localStorage: storage),
        );
        authStorage = storage;
        cloud = CloudSync(client: Supabase.instance.client, store: store);
        await cloud.startAutomatic(
          deviceId: controller.deviceId,
          platform: Platform.isWindows ? 'Windows' : 'Android',
          since: () => accountDay(controller.now, controller.location).$1,
          onDownloaded: controller.reloadSharedState,
        );
        controller.onSharedChange = cloud.requestSync;
        void offerAi() => controller.askAi = cloud?.aiCheck;
        cloud.addListener(offerAi);
        offerAi();
      } catch (error) {
        startupWarning = [
          ?startupWarning,
          'Cloud setup failed; local mode remains available. $error',
        ].join(' ');
      }
    }
    DesktopLifecycle? desktop;
    Future<void> Function()? enableWindowsStartup;
    Future<void>? closing;
    Future<void> quit() => closing ??= () async {
      try {
        try {
          await cloud?.close();
        } catch (_) {}
        try {
          await controller.browserBridge?.close();
        } catch (_) {}
        try {
          await controller.updates?.close();
        } catch (_) {}
        try {
          controller.dispose();
        } catch (_) {}
        try {
          await store.close();
        } catch (_) {}
        try {
          await desktop?.dispose();
        } catch (_) {}
      } finally {
        if (Platform.isWindows) {
          await windowManager.destroy();
        } else {
          await SystemNavigator.pop();
        }
      }
    }();
    Future<void> resetDevice() async {
      try {
        await DeviceData(
          controller: controller,
          cloud: cloud,
          authStorage: authStorage,
        ).reset();
        await desktop?.disableStartup();
        await quit();
      } catch (error) {
        // A block that began behind the question: nothing was changed yet.
        if (error is StrictModeLocked || error is UnlockPauseNeeded) rethrow;
        // A partial reset must not return to a runtime with disposed sync or
        // sealed credentials. Keep only a safe, closable recovery surface.
        runApp(
          MaterialApp(
            theme: grindsetTheme(Brightness.light),
            darkTheme: grindsetTheme(Brightness.dark),
            home: Scaffold(
              body: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Reset could not finish'),
                      const SizedBox(height: 16),
                      SelectableText(
                        '${controller.accountDeleted ? 'Your cloud account was deleted, though local cleanup did not finish.' : 'Some steps may have completed. Cloud records were not deleted.'} Close and reopen Grindset before retrying.\n\n$error',
                      ),
                      const SizedBox(height: 24),
                      FilledButton(
                        onPressed: quit,
                        child: const Text('Close Grindset'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        if (Platform.isWindows) await windowManager.setPreventClose(false);
        return;
      }
    }

    if (Platform.isWindows) {
      final bridge = BrowserBridge(
        store: store,
        now: () => controller.now,
        trackingEnabled: () => controller.trackingEnabled,
        restrictions: controller.websiteRestrictions,
        askForPass: (host, reason) =>
            controller.requestPass('web:$host', name: host, reason: reason),
        siteStatus: controller.siteStatus,
        limitSite: controller.limitSite,
      );
      try {
        await bridge.start();
        controller.browserBridge = bridge;
      } catch (error) {
        startupWarning = [
          ?startupWarning,
          'The browser extension bridge could not start. App tracking still works: $error',
        ].join(' ');
      }
      desktop = DesktopLifecycle(
        quit: quit,
        manageStartup: customDirectory == null,
      );
      try {
        await desktop.initialize(background: args.contains('--background'));
        controller.restrictWindowsApp = desktop.showRestriction;
        if (customDirectory == null) unawaited(desktop.removeStrictModeTask());
        // The controller changes every second, in the tray too.
        void showTrayHover() =>
            unawaited(desktop!.setTrayHover(controller.earnedBalance?.tooltip));
        controller.addListener(showTrayHover);
        showTrayHover();
        desktop.onStudy = (start, source) => unawaited(
          (start ? controller.startStudy(source) : controller.endStudy())
              .catchError((Object _) {}),
        );
        void showStudyItem() => unawaited(
          desktop!
              .setStudyItem(
                controller.studySwitch,
                shortcut: controller.studyHotkeyRegistered
                    ? AppController.studyShortcut
                    : null,
              )
              .catchError((_) {}),
        );
        controller.addListener(showStudyItem);
        showStudyItem();
        controller.addListener(() {
          if (controller.blockedSource == null) {
            unawaited(
              desktop!.dismissRestriction().catchError((Object error) {
                controller.reportRestrictionFailure(error);
              }),
            );
          }
        });
        controller.requestForegroundCheck();
      } catch (error) {
        startupWarning = [
          ?startupWarning,
          'Tray setup failed. Background operation is not ready: $error',
        ].join(' ');
        // Do not hide the only window when no usable tray exists.
        await windowManager.setPreventClose(false);
        await windowManager.show();
      }
      // The startup entry is added when tracking is turned on, but it can be
      // lost later (a reinstall removes it). Restore it on every launch.
      if (controller.trackingEnabled) {
        try {
          await desktop.restoreStartup();
        } catch (error) {
          startupWarning ??=
              'Grindset could not add itself to Windows startup: $error';
        }
      }
      // Shown in Settings. Task Manager can turn startup off at any time.
      void checkStartup() {
        try {
          controller.windowsStartup = desktop!.startupEnabled();
        } catch (_) {
          controller.windowsStartup = false;
        }
      }

      checkStartup();
      Timer.periodic(const Duration(seconds: 30), (_) => checkStartup());
      enableWindowsStartup = () async {
        await desktop!.enableStartup();
        checkStartup();
      };
    }
    try {
      controller.appVersion = (await PackageInfo.fromPlatform()).version;
    } catch (error) {
      startupWarning ??=
          'Grindset could not read its version, so it cannot look for updates: $error';
    }
    final alerts = controller.completionAlerts;
    if (controller.appVersion case final installed?
        when checksForUpdates(
          windows: Platform.isWindows,
          android: Platform.isAndroid,
          flavor: appFlavor,
        )) {
      controller.updates = UpdateWatch(
        store: store,
        installed: installed,
        android: Platform.isAndroid,
        now: () => controller.now,
        open: openInBrowser,
        notify: alerts == null
            ? null
            : (release, download) =>
                  alerts.showUpdate(release.version, download),
      );
    }
    runApp(
      GrindsetApp(
        controller: controller,
        cloud: cloud,
        startupWarning: startupWarning,
        enableStartup: desktop?.manageStartup == true
            ? enableWindowsStartup
            : null,
        exportData: () => ExportFiles.save(store, exportedAt: controller.now),
        resetDevice: resetDevice,
        changes: switch ((desktop, Platform.isAndroid)) {
          (final desktop?, _) => WhileVisible(
            Listenable.merge([controller, ?cloud]),
            desktop.visible,
          ),
          (_, true) => WhileVisible(
            Listenable.merge([controller, ?cloud]),
            AppVisibility(),
          ),
          _ => null,
        },
      ),
    );
    if (alerts != null) {
      // A button starts its timer without opening the window; the notice
      // itself, or a button while a session runs, opens Grindset.
      try {
        await alerts.bindTimerActions(
          (start) => unawaited(() async {
            var started = false;
            if (start != null) {
              try {
                started = await controller.startFromNotice(start);
              } catch (_) {}
            }
            if (!started) await desktop?.show();
          }()),
        );
      } catch (error, stack) {
        FlutterError.reportError(
          FlutterErrorDetails(exception: error, stack: stack),
        );
      }
    }
    if (alerts != null && controller.updates != null) {
      // After runApp: opening the browser needs the window or activity.
      try {
        await alerts.bindUpdateActions((version, {required download}) {
          if (download) {
            unawaited(
              controller.updates!
                  .download(version)
                  .catchError((Object _) => false),
            );
          } else if (desktop != null) {
            unawaited(desktop.show());
          }
        });
      } catch (error, stack) {
        FlutterError.reportError(
          FlutterErrorDetails(exception: error, stack: stack),
        );
      }
    }
  } catch (error) {
    runApp(
      MaterialApp(
        theme: grindsetTheme(Brightness.light),
        darkTheme: grindsetTheme(Brightness.dark),
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: SelectableText(
                'Grindset could not open its local database or platform settings.\n\n$error\n\nYour data has not been reset. Fix the issue and restart.',
              ),
            ),
          ),
        ),
      ),
    );
    if (Platform.isWindows) {
      // The runner no longer overrides Dart visibility on its first frame.
      // Fatal startup must still expose a closable window, even at sign-in.
      await windowManager.ensureInitialized();
      await windowManager.setPreventClose(false);
      await windowManager.show();
    }
  }
}

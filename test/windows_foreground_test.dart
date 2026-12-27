import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/platform/native_tracker.dart';
import 'package:grindset/platform/windows_browsers.dart';

void main() {
  test("Minecraft's own Java is Minecraft, other Java apps are not", () {
    for (final path in [
      r'C:\Users\Me\AppData\Local\Packages\Microsoft.4297127D64EC6_8wekyb3d8bbwe\LocalCache\Local\runtime\java-runtime-delta\windows-x64\java-runtime-delta\bin\javaw.exe',
      r'C:\Users\Me\AppData\Roaming\PrismLauncher\java\java-runtime-epsilon\bin\javaw.exe',
      r'C:\Users\Me\AppData\Roaming\.minecraft\runtime\jre-legacy\windows-x64\jre-legacy\bin\JavaW.exe',
      r'C:\XboxGames\Minecraft Launcher\Content\Minecraft.exe',
    ]) {
      expect(NativeTracker.windowsExecutable(path), 'minecraft.exe');
    }
    for (final (path, name) in [
      (r'C:\Program Files\Archi\jre\bin\javaw.exe', 'javaw.exe'),
      (r'C:\Program Files\Java\jdk-21\bin\javaw.exe', 'javaw.exe'),
      (r'C:\Minecraft\tools\Editor.exe', 'editor.exe'),
    ]) {
      expect(NativeTracker.windowsExecutable(path), name);
    }
  });

  test('a browser is read from its registry command', () {
    expect(
      browserSource(r'"C:\Program Files\Vivaldi\Application\vivaldi.exe"'),
      'windows:vivaldi.exe',
    );
    expect(
      browserSource(r'"C:\My Browser\Some.Browser.EXE" --start "x.exe"'),
      'windows:some.browser.exe',
    );
    expect(
      browserSource(r'C:\Program Files\Internet Explorer\iexplore.exe'),
      'windows:iexplore.exe',
    );
    expect(browserSource(r'C:\Tools\open.cmd'), isNull);
    expect(browserSource(''), isNull);
  });

  test('Windows lists its installed browsers', () {
    expect(windowsBrowsers(), contains('windows:iexplore.exe'));
  }, testOn: 'windows');

  test(
    'a Store app is named after the hosted app but keeps the frame host pid',
    () {
      final app = NativeTracker.windowsForeground(
        'applicationframehost.exe',
        1200,
        hostedName: 'spotify.exe',
      );
      expect(app?.source, 'windows:spotify.exe');
      expect(app?.label, 'spotify');
      expect(app?.processId, 1200);
    },
  );

  test('a Store app checks sound and media on the hosted app\'s own pid', () async {
    final app = NativeTracker.windowsForeground(
      'applicationframehost.exe',
      1200,
      hostedName: 'spotify.exe',
      hostedProcessId: 3400,
    );
    expect(app?.processId, 1200);
    expect(app?.mediaProcessId, 3400);
    expect(
      NativeTracker.windowsForeground('code.exe', 42)?.mediaProcessId,
      0,
    );
    expect(
      NativeTracker.windowsForeground(
        'applicationframehost.exe',
        1200,
        hostedProcessId: 3400,
      )?.mediaProcessId,
      0,
      reason: 'an unreadable hosted app is not used',
    );

    TestWidgetsFlutterBinding.ensureInitialized();
    final sent = <Map<Object?, Object?>>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeTracker.windowsChannel, (call) async {
          sent.add(call.arguments as Map<Object?, Object?>);
          return <String, Object>{'current': true};
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeTracker.windowsChannel, null),
    );
    final tracker = NativeTracker();
    await tracker.windowsActivity(1200, mediaProcessId: 3400);
    await tracker.windowsActivity(42);
    expect(sent[0]['pid'], 1200);
    expect(sent[0]['mediaPid'], 3400);
    expect(sent[1]['pid'], 42);
    expect(sent[1]['mediaPid'], 42);
  });

  test('a frame host without a readable hosted app stays the frame host', () {
    final app = NativeTracker.windowsForeground(
      'applicationframehost.exe',
      1200,
    );
    expect(app?.source, 'windows:applicationframehost.exe');
    expect(app?.processId, 1200);
  });

  test('an ordinary app keeps its own name and pid', () {
    final app = NativeTracker.windowsForeground('code.exe', 42);
    expect(app?.source, 'windows:code.exe');
    expect(app?.processId, 42);
  });

  test('the lock screen is never an app in front, hosted or not', () {
    expect(NativeTracker.windowsForeground('lockapp.exe', 7), isNull);
    expect(
      NativeTracker.windowsForeground(
        'applicationframehost.exe',
        7,
        hostedName: 'lockapp.exe',
      ),
      isNull,
    );
  });
}

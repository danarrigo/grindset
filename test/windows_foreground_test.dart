import 'package:flutter_test/flutter_test.dart';
import 'package:grindset/platform/native_tracker.dart';

void main() {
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

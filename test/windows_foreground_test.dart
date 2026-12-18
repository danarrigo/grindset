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
